defmodule Koba.Board do
  @moduledoc """
  The open tickets of all repositories, or of a selection.

  Names of repositories compare without case, as on GitHub.
  """

  alias Koba.{Observer, Pulls, Workspace}

  @doc "`only` is a list of repository names. An empty list means all."
  def report(only \\ []) do
    local = Workspace.local_tickets()
    index = Pulls.index()
    all = Observer.reads()

    shown =
      for read <- all, selected?(read.name, only) do
        tickets = Workspace.with_progress(read.name, read.tickets, local)
        %{read | tickets: with_pulls(tickets, index)}
      end

    tickets = Enum.flat_map(shown, & &1.tickets)

    %{
      names: Enum.map(all, & &1.name),
      repositories: Enum.map(shown, &summary/1),
      tickets: tickets,
      waiting:
        tickets
        |> Enum.filter(&(&1.finding.waiting_for == :person))
        |> Enum.sort_by(& &1.finding.since, DateTime),
      # The oldest read: each ticket on the page is at least as new.
      read_at: shown |> Enum.map(& &1.read_at) |> Enum.min(DateTime, fn -> nil end)
    }
  end

  def ticket(repository, number) do
    with {:ok, ticket} <- Koba.Tickets.Store.fetch(repository, number) do
      [ticket] = repository |> Workspace.with_progress([ticket]) |> with_pulls(Pulls.index())
      {:ok, ticket}
    end
  end

  defp with_pulls(tickets, index),
    do: Enum.map(tickets, &Map.put(&1, :pulls, Pulls.of(&1, &1.repository, index)))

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

  @doc "Work on this computer that is not in main."
  def in_work?(ticket), do: Enum.any?(ticket.work, &(&1["commits"] + &1["changes"] > 0))

  defp summary(repository) do
    tickets = repository.tickets

    %{
      name: repository.name,
      open: length(tickets),
      active: Enum.count(tickets, &(not idle?(&1))),
      waiting: Enum.count(tickets, &(&1.finding.waiting_for == :person)),
      in_work: Enum.count(tickets, &in_work?/1)
    }
  end
end
