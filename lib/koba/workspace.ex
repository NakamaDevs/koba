defmodule Koba.Workspace do
  @moduledoc "All repositories of the workspace, their activity, and the local work."

  alias Koba.Repo
  alias Koba.Tickets.Progress
  alias Koba.Workspace.{Local, Read}

  @topic "workspace"
  @id 1

  def subscribe, do: Phoenix.PubSub.subscribe(Koba.PubSub, @topic)

  @doc """
  Saves the two reads separately, so an error of GitHub keeps its last good data.
  GitHub is first, because it says which repositories have tickets.
  """
  def observe(scan \\ &scan/0, read \\ &read_github/0) do
    result =
      with {:ok, counts} <- read.() do
        save(github: %{"repositories" => counts}, github_read_at: now())
        :ok
      end

    %{repositories: repositories, tickets: tickets} = scan.()
    save(local: %{"repositories" => repositories, "tickets" => tickets}, local_read_at: now())

    Phoenix.PubSub.broadcast(Koba.PubSub, @topic, :workspace_observed)
    result
  end

  @doc "The repositories whose tickets Koba reads."
  def sources do
    for item <- last_read().github["repositories"],
        (item["issues"] || 0) > 0,
        !item["archived"],
        do: item["repository"]
  end

  def report do
    read = last_read()
    rows = rows(read.local["repositories"], read.github["repositories"])

    %{
      repositories: rows,
      totals: totals(rows),
      local_read_at: read.local_read_at,
      github_read_at: read.github_read_at
    }
  end

  @doc "Adds the repository, the local work, and the step to the tickets of a repository."
  def with_progress(repository, tickets) do
    local = last_read().local["tickets"][String.downcase(repository)] || %{}
    on_main = MapSet.new(local["on_main"] || [])

    for ticket <- tickets do
      work = Map.get(local["work"] || %{}, to_string(ticket.number), [])
      step = Progress.at(ticket.board_status, work, ticket.number in on_main)
      Map.merge(Map.from_struct(ticket), %{repository: repository, work: work, step: step})
    end
  end

  @doc "The folder of a repository on this computer, or nil."
  def clone(repository, repositories \\ last_read().local["repositories"]) do
    found =
      Enum.find(repositories, &(key(&1) == String.downcase(repository) and !&1["submodule"]))

    found && Path.join(Application.fetch_env!(:koba, :workspace), found["path"])
  end

  defp scan do
    repositories = Local.scan(Application.fetch_env!(:koba, :workspace))

    tickets =
      for repository <- sources(), directory = clone(repository, repositories), into: %{} do
        {String.downcase(repository),
         %{"work" => Local.ticket_work(directory), "on_main" => Local.main_tickets(directory)}}
      end

    %{repositories: repositories, tickets: tickets}
  end

  defp read_github do
    Enum.reduce_while(Application.fetch_env!(:koba, :owners), {:ok, []}, fn owner, {:ok, all} ->
      case Koba.GitHub.Client.repositories(owner) do
        {:ok, repositories} -> {:cont, {:ok, all ++ repositories}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp rows(local, github) do
    counts = Map.new(github, &{key(&1), &1})
    cloned = MapSet.new(local, &key/1)
    root = Enum.find(local, &(&1["path"] == "."))

    # Other owners can have many repositories that are not a part of the workspace.
    cloud =
      for item <- github,
          root && owner(item) == owner(root),
          key(item) not in cloned,
          do: row(%{"path" => nil, "parent" => "."}, item)

    (Enum.map(local, &row(&1, counts[key(&1)])) ++ cloud)
    |> Enum.group_by(& &1.parent)
    |> tree(nil, 0)
  end

  defp tree(by_parent, parent, depth) do
    by_parent
    |> Map.get(parent, [])
    |> Enum.sort_by(&{-&1.commits, -unix(&1.last_activity), &1.name})
    |> Enum.flat_map(fn row ->
      below = if row.path, do: tree(by_parent, row.path, depth + 1), else: []
      [%{row | depth: depth} | below]
    end)
  end

  defp row(local, github) do
    by_day = local["commits"] || %{}
    days = Enum.map(Local.days(), &{&1, Map.get(by_day, Date.to_iso8601(&1), 0)})
    local_commits = days |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    repository = local["repository"] || github["repository"]

    %{
      path: local["path"],
      parent: local["parent"],
      depth: 0,
      name: name(local["path"], repository),
      repository: repository,
      url: github["url"],
      local?: local["path"] != nil,
      submodule?: local["submodule"] == true,
      meta?: local["meta"] == true,
      archived?: github["archived"] == true,
      worktrees: local["worktrees"],
      linear: local["linear"],
      issues: github["issues"],
      pulls: github["pulls"],
      commits: max(local_commits, github["commits"] || 0),
      days: days,
      last_activity: latest(time(local["last_commit_at"]), time(github["pushed_at"]))
    }
  end

  defp name(path, repository) when path in [nil, "."] and is_binary(repository),
    do: repository |> String.split("/") |> List.last()

  defp name(path, _repository), do: Path.basename(path)

  # The same repository can have two clones. Count it one time.
  defp totals(rows) do
    unique = Enum.uniq_by(rows, &((&1.repository && String.downcase(&1.repository)) || &1.path))

    %{
      repositories: length(unique),
      active: Enum.count(unique, &(&1.commits > 0)),
      commits: sum(unique, :commits),
      issues: sum(unique, :issues),
      pulls: sum(unique, :pulls)
    }
  end

  defp sum(rows, field), do: rows |> Enum.map(&(Map.get(&1, field) || 0)) |> Enum.sum()

  defp key(%{"repository" => nil}), do: nil
  defp key(%{"repository" => repository}), do: String.downcase(repository)
  defp owner(item), do: item |> key() |> to_string() |> String.split("/") |> hd()

  defp latest(nil, time), do: time
  defp latest(time, nil), do: time
  defp latest(one, two), do: Enum.max([one, two], DateTime)

  defp unix(nil), do: 0
  defp unix(time), do: DateTime.to_unix(time)

  defp time(nil), do: nil

  defp time(text) do
    {:ok, time, _offset} = DateTime.from_iso8601(text)
    time
  end

  defp now, do: DateTime.utc_now(:second)
  defp last_read, do: Repo.get(Read, @id) || %Read{}

  defp save(changes) do
    %Read{id: @id}
    |> struct!(changes)
    |> Repo.insert!(on_conflict: {:replace, Keyword.keys(changes)}, conflict_target: :id)
  end
end
