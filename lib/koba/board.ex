defmodule Koba.Board do
  @moduledoc """
  The open tickets of all repositories, or of a selection.

  Names of repositories compare without case, as on GitHub.
  """

  alias Koba.{Observer, Workspace}

  @doc "`only` is a list of repository names. An empty list means all."
  def report(only \\ []) do
    all =
      for {name, read_at} <- Observer.reads() do
        %{name: name, read_at: read_at, tickets: tickets(name, only)}
      end

    shown = Enum.filter(all, &selected?(&1.name, only))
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
      [ticket] = Workspace.with_progress(repository, [ticket])
      {:ok, ticket}
    end
  end

  def selected?(_name, []), do: true
  def selected?(nil, _only), do: false
  def selected?(name, only), do: String.downcase(name) in Enum.map(only, &String.downcase/1)

  @doc "Work on this computer that is not in main."
  def in_work?(ticket), do: Enum.any?(ticket.work, &(&1["commits"] + &1["changes"] > 0))

  defp tickets(name, only) do
    if selected?(name, only),
      do: Workspace.with_progress(name, Observer.report(name).tickets),
      else: []
  end

  defp summary(repository) do
    tickets = repository.tickets

    %{
      name: repository.name,
      open: length(tickets),
      waiting: Enum.count(tickets, &(&1.finding.waiting_for == :person)),
      in_work: Enum.count(tickets, &in_work?/1)
    }
  end
end
