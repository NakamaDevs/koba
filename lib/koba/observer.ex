defmodule Koba.Observer do
  @moduledoc "Reads a repository, saves a finding for each issue, and reports them."

  import Ecto.Query, only: [from: 2]

  alias Koba.Observer.Read
  alias Koba.Repo
  alias Koba.Tickets.{Rules, Store}

  @topic "observer"

  def subscribe, do: Phoenix.PubSub.subscribe(Koba.PubSub, @topic)

  @doc "An error changes nothing, so the last good state stays."
  def observe(repository, read \\ &Koba.GitHub.Client.read/1) do
    with {:ok, %{issues: issues, tags: tags}} <- read.(repository),
         tickets = Enum.map(issues, &Store.dump(&1, Rules.infer(&1, tags: tags))),
         :ok <- save(repository, tickets) do
      Repo.insert!(
        %Read{repository: repository, read_at: DateTime.utc_now(:second), tickets: tickets},
        on_conflict: {:replace, [:read_at, :tickets]},
        conflict_target: :repository
      )

      Phoenix.PubSub.broadcast(Koba.PubSub, @topic, :observed)
    end
  end

  @doc "Each repository that Koba read, with its open tickets and the time of its last good read."
  def reads do
    for read <- Repo.all(from r in Read, order_by: r.repository) do
      %{
        name: read.repository,
        read_at: read.read_at,
        tickets: Enum.map(read.tickets, &Store.load/1)
      }
    end
  end

  def names, do: Repo.all(from r in Read, order_by: r.repository, select: r.repository)

  @doc "The number of open tickets of each repository, by tracker. The names are in lower case."
  def counts do
    for read <- reads(), into: %{} do
      {linear, github} = Enum.split_with(read.tickets, &is_binary(&1.number))
      {String.downcase(read.name), %{github: length(github), linear: length(linear)}}
    end
  end

  def report(repository) do
    case Repo.get(Read, repository) do
      nil -> %{last_good_read: nil, tickets: []}
      read -> %{last_good_read: read.read_at, tickets: Enum.map(read.tickets, &Store.load/1)}
    end
  end

  # Most tickets are the same as at the last read, and their agents have them.
  defp save(repository, tickets) do
    last = Repo.get(Read, repository)
    known = MapSet.new((last && last.tickets) || [])

    tickets
    |> Enum.reject(&(&1 in known))
    |> Enum.reduce_while(:ok, fn ticket, :ok ->
      case Store.save(repository, ticket["number"], ticket) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:save, ticket["number"], reason}}}
      end
    end)
  end
end
