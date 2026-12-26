defmodule Koba.Cleanup do
  @moduledoc """
  What closed tickets left on this computer, and which of it is safe to clean.

  Koba removes nothing. See `docs/specs/k5-leftovers.md`.
  """

  alias Koba.Cleanup.{Disk, Read}
  alias Koba.{Board, Flow, Pulls, Repo, Trackers, Workspace}

  @topic "cleanup"
  @id 1

  def subscribe, do: Phoenix.PubSub.subscribe(Koba.PubSub, @topic)

  def observe(disk \\ &disk/0, closed \\ &closed/0) do
    %{items: items, shared: shared} = disk.()
    save(disk: %{"items" => items, "shared" => shared}, read_at: DateTime.utc_now(:second))

    result =
      with {:ok, tickets} <- closed.() do
        save(closed: %{"tickets" => tickets})
        :ok
      end

    Phoenix.PubSub.broadcast(Koba.PubSub, @topic, :cleanup_observed)
    result
  end

  @doc "`only` is a list of repository names. An empty list means all."
  def report(only \\ []) do
    read = Repo.get(Read, @id) || %Read{}
    shown = &Board.selected?(&1["repository"], only)
    by_ticket = read.disk["items"] |> Enum.filter(shown) |> Enum.group_by(&key/1)
    closed = Enum.filter(read.closed["tickets"], shown)

    tickets =
      for ticket <- closed, items = by_ticket[key(ticket)] do
        Map.merge(group(items), %{
          repository: ticket["repository"],
          number: ticket["number"],
          title: ticket["title"],
          url: ticket["url"],
          closed_on: String.slice(ticket["closed_at"], 0, 10)
        })
      end

    other =
      for {{repository, nil}, items} <- by_ticket,
          do: Map.put(group(items), :repository, repository)

    all = Enum.flat_map(tickets, & &1.items)

    %{
      tickets: Enum.sort_by(tickets, &{-&1.kb, Board.order(&1.number)}),
      other: Enum.sort_by(other, &(-&1.kb)),
      closed: length(closed),
      kb: sum(all, "kb"),
      safe_kb: all |> Enum.filter(&match?({:safe, _}, verdict([&1]))) |> sum("kb"),
      shared: read.disk["shared"],
      read_at: read.read_at
    }
  end

  @doc "When a ticket was closed, or nil when the last read of the closed ones does not have it."
  def closed_at(repository, number) do
    read = Repo.get(Read, @id) || %Read{}
    name = String.downcase(repository)

    ticket =
      Enum.find(
        read.closed["tickets"] || [],
        &(&1["number"] == number and String.downcase(&1["repository"]) == name)
      )

    with %{"closed_at" => text} <- ticket,
         {:ok, time, _offset} <- DateTime.from_iso8601(text),
         do: time,
         else: (_ -> nil)
  end

  defp key(item), do: {item["repository"], item["number"]}

  @doc "Whether all items are safe to clean. Only a clear answer to each question is safe."
  def verdict(items) do
    in_use = if Enum.any?(items, &(&1["in_use"] == true)), do: ["a program runs in it"], else: []

    bases = items |> Enum.flat_map(&(&1["bases"] || [])) |> Enum.uniq()
    bases = if bases == [], do: "main", else: Enum.join(bases, " or ")

    reasons =
      count(items, "commits", "commit not in #{bases}", "commits not in #{bases}") ++
        count(items, "changes", "changed file", "changed files") ++
        if(Enum.any?(items, &(is_nil(&1["commits"]) or is_nil(&1["changes"]))),
          do: ["Git gave no answer"],
          else: []
        ) ++
        if(Enum.any?(items, &is_nil(&1["in_use"])), do: ["use is not known"], else: [])

    cond do
      in_use != [] -> {:in_use, in_use ++ reasons}
      reasons != [] -> {:check, reasons}
      true -> {:safe, []}
    end
  end

  defp count(items, field, one, many) do
    case sum(items, field) do
      0 -> []
      1 -> ["1 #{one}"]
      number -> ["#{number} #{many}"]
    end
  end

  defp group(items) do
    %{
      items: Enum.sort_by(items, &{-&1["kb"], &1["branch"]}),
      kb: sum(items, "kb"),
      build_kb: sum(items, "build_kb"),
      verdict: verdict(items)
    }
  end

  defp sum(items, field), do: items |> Enum.map(&(&1[field] || 0)) |> Enum.sum()

  defp disk do
    repositories = Workspace.sources()

    used = Disk.used_folders()
    config = Workspace.config()
    teams = config["linear"]["teams"]
    merged = Pulls.merged()

    items =
      for repository <- repositories,
          directory = Workspace.clone(repository),
          default = Workspace.default_branch(repository, directory, config),
          stages = Flow.stages(config, repository, default),
          pulls = safe(merged[String.downcase(repository)]),
          item <- Disk.items(directory, used, teams, stages, pulls),
          do: Map.put(item, "repository", repository)

    %{
      items: items,
      shared: Disk.shared(Application.fetch_env!(:koba, :shared_caches), repositories)
    }
  end

  defp safe(pulls), do: Enum.filter(pulls || [], & &1["place"].safe?)

  defp closed do
    with {:ok, github} <- closed_github(),
         {:ok, linear} <- closed_linear(),
         do: {:ok, github ++ linear}
  end

  defp closed_github do
    config = Workspace.config()

    Workspace.sources()
    |> Enum.filter(&Koba.Config.github_issues?(config, &1))
    |> Enum.reduce_while({:ok, []}, fn repository, {:ok, all} ->
      case Koba.GitHub.Client.closed(repository) do
        {:ok, tickets} ->
          {:cont, {:ok, all ++ Enum.map(tickets, &Map.put(&1, "repository", repository))}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  # Linear can have thousands of closed issues. Koba asks only for those on this disk.
  defp closed_linear do
    items = for item <- Repo.get(Read, @id).disk["items"], is_binary(item["number"]), do: item
    numbers = items |> Enum.map(& &1["number"]) |> Enum.uniq()

    case Trackers.closed(numbers, Workspace.config()) do
      {:ok, tickets} ->
        by_number = Map.new(tickets, &{&1["number"], &1})

        {:ok,
         for {repository, number} <- items |> Enum.map(&key/1) |> Enum.uniq(),
             ticket = by_number[number] do
           Map.put(ticket, "repository", repository)
         end}

      {:error, :no_linear_key} ->
        {:ok, []}

      error ->
        error
    end
  end

  defp save(changes) do
    %Read{id: @id}
    |> struct!(changes)
    |> Repo.insert!(on_conflict: {:replace, Keyword.keys(changes)}, conflict_target: :id)
  end
end
