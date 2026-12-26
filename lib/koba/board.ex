defmodule Koba.Board do
  @moduledoc """
  The open tickets of all repositories, or of a selection.

  Names of repositories compare without case, as on GitHub.
  """

  alias Koba.{Cleanup, Observer, Pulls, Work, Workspace}
  alias Koba.Tickets.{Finding, Progress}

  @doc """
  `only` is a list of repository names. An empty list means all. The states are from the last read
  of the tracker. `with_agents/2` adds the agents, and says what waits for the owner.
  """
  def report(only \\ []) do
    local = Workspace.local_tickets()
    index = Pulls.index()
    all = Observer.reads()

    shown =
      for read <- all, selected?(read.name, only) do
        %{read | tickets: Workspace.with_progress(read.name, read.tickets, local, index)}
      end

    tickets = Enum.flat_map(shown, & &1.tickets)

    %{
      names: Enum.map(all, & &1.name),
      repositories: Enum.map(shown, &summary/1),
      tickets: tickets,
      # The oldest read: each ticket on the page is at least as new.
      read_at: shown |> Enum.map(& &1.read_at) |> Enum.min(DateTime, fn -> nil end)
    }
  end

  def ticket(repository, number) do
    with {:ok, ticket} <- Koba.Tickets.Store.fetch(repository, number) do
      [ticket] = Workspace.with_progress(repository, [ticket])
      {:ok, closed(ticket)}
    end
  end

  # Koba reads only open issues, so the saved state of a closed one is old. The list of the closed
  # ones can also be old: an issue can open again.
  defp closed(ticket) do
    open? = Enum.any?(Observer.report(ticket.repository).tickets, &(&1.number == ticket.number))
    closed_at = if !open?, do: Cleanup.closed_at(ticket.repository, ticket.number)

    if closed_at do
      finding = %Finding{
        state: :done,
        rule: "issue_closed",
        quote: "The issue is closed.",
        source_url: ticket.url,
        since: closed_at
      }

      %{ticket | finding: finding, step: Progress.step(20, "The issue is closed.")}
    else
      ticket
    end
  end

  @doc """
  The report with the state of each agent, for a page. `work` is the map of `KobaWeb.WorkHook`. It
  changes at once, and the report changes only with a read of the tracker.
  """
  def with_agents(board, work) do
    tickets = Enum.map(board.tickets, &with_agent(&1, work))
    waiting = Enum.filter(tickets, &(&1.finding.waiting_for == :person))
    counts = Enum.frequencies_by(waiting, & &1.repository)

    Map.merge(board, %{
      tickets: tickets,
      waiting: Enum.sort_by(waiting, & &1.finding.since, DateTime),
      repositories:
        Enum.map(board.repositories, &Map.put(&1, :waiting, Map.get(counts, &1.name, 0)))
    })
  end

  @doc "The ticket with the state of its agent. A ticket that is done stays done."
  def with_agent(%{finding: %{state: :done}} = ticket, _work), do: ticket

  def with_agent(ticket, work) do
    asking = Work.of(work.asking, ticket)
    active = Work.of(work.active, ticket)

    cond do
      # The program of this agent can have an end, and its question is still open.
      asking -> %{ticket | finding: agent(:decision, asking.run, nil)}
      active -> %{ticket | finding: agent(Work.phase(active, []), active, step(work, ticket))}
      true -> ticket
    end
  end

  # The same step as on the page.
  defp step(work, ticket) do
    step = Work.step(work.active, ticket)
    (step && step.number) || 1
  end

  defp agent(phase, run, step) do
    {rule, state, waiting_for, text} =
      case phase do
        :decision ->
          {"agent_question", :waiting_answer, :person, "The agent has an open question."}

        :done ->
          {"agent_done", :done, nil, "The agent says that it is done."}

        :works ->
          {"agent_step", state(step), :agent, "The agent works at step #{step}."}

        _ ->
          {"agent_step", state(step), :person,
           "The agent stopped at step #{step}, without a question."}
      end

    %Finding{
      state: state,
      rule: rule,
      quote: text,
      since: run.changed_at,
      waiting_for: waiting_for
    }
  end

  defp state(step) when step in 1..5, do: :clarifying
  defp state(step) when step in 6..9, do: :building
  defp state(step) when step in 10..14, do: :verifying
  defp state(step) when step in 16..18, do: :releasing
  defp state(_step), do: :accepting

  def selected?(_name, []), do: true
  def selected?(nil, _only), do: false
  def selected?(name, only), do: String.downcase(name) in Enum.map(only, &String.downcase/1)

  @doc "A sort key: APP-9 is before APP-10."
  def order(number) when is_integer(number), do: {"", number}

  def order(number) do
    [team, number] = String.split(number, "-")
    {team, String.to_integer(number)}
  end

  @doc "Nothing shows that somebody started this ticket."
  def idle?(ticket), do: match?(%{number: 1}, ticket.step)

  @doc "Work on this computer that no stage has."
  def in_work?(ticket), do: Enum.any?(ticket.work, &(&1["commits"] + &1["changes"] > 0))

  defp summary(repository) do
    tickets = repository.tickets

    %{
      name: repository.name,
      open: length(tickets),
      active: Enum.count(tickets, &(not idle?(&1))),
      in_work: Enum.count(tickets, &in_work?/1)
    }
  end
end
