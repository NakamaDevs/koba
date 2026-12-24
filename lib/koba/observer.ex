defmodule Koba.Observer do
  @moduledoc "Reads a repository, saves a finding for each issue, and reports them."

  alias Koba.Observer.Read
  alias Koba.Repo
  alias Koba.Tickets.{Rules, Store}

  @topic "observer"

  def subscribe, do: Phoenix.PubSub.subscribe(Koba.PubSub, @topic)

  @doc "An error changes nothing, so the last good state stays."
  def observe(repository, read \\ &Koba.GitHub.Client.read/1) do
    with {:ok, %{issues: issues, tags: tags}} <- read.(repository),
         :ok <- save(repository, issues, tags) do
      Repo.insert!(
        %Read{
          repository: repository,
          read_at: DateTime.utc_now(:second),
          open_issues: issues |> Enum.map(& &1.number) |> Enum.sort()
        },
        on_conflict: {:replace, [:read_at, :open_issues]},
        conflict_target: :repository
      )

      Phoenix.PubSub.broadcast(Koba.PubSub, @topic, :observed)
    end
  end

  @doc "Each repository that Koba read, with the time of its last good read."
  def reads do
    import Ecto.Query
    Repo.all(from r in Read, order_by: r.repository, select: {r.repository, r.read_at})
  end

  def report(repository) do
    case Repo.get(Read, repository) do
      nil ->
        %{last_good_read: nil, tickets: []}

      read ->
        tickets =
          for number <- read.open_issues do
            {:ok, ticket} = Store.fetch(repository, number)
            ticket
          end

        %{last_good_read: read.read_at, tickets: tickets}
    end
  end

  defp save(repository, issues, tags) do
    Enum.reduce_while(issues, :ok, fn issue, :ok ->
      case Store.observe(repository, issue, Rules.infer(issue, tags: tags)) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:save, issue.number, reason}}}
      end
    end)
  end
end
