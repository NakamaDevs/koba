defmodule Koba.Workspace do
  @moduledoc "All repositories of the workspace, their activity, and the local work."

  alias Koba.{Config, Flow, Pulls, Repo}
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

  @doc "The path of the file that describes the workspace."
  def config_path do
    Application.get_env(:koba, :config_file) ||
      Path.join(Application.fetch_env!(:koba, :workspace), "koba.json")
  end

  @doc "Reads the file. An error keeps the last good file, and the page shows the error."
  def read_config(path \\ config_path()) do
    result = Config.load(path)

    case result do
      {:ok, config} -> save(config: config, config_error: nil)
      {:error, message} -> save(config_error: message)
    end

    with {:ok, _config} <- result, do: :ok
  end

  # The saved file can be older than the fields that this version knows.
  def config, do: Map.merge(Config.empty(), last_read().config || %{})

  def config_error, do: last_read().config_error

  @doc "The GitHub accounts from the file, or from the local settings."
  def owners(config) do
    case config["github_owners"] do
      [] -> Application.fetch_env!(:koba, :owners)
      owners -> owners
    end
  end

  @doc "The repositories whose tickets Koba reads."
  def sources do
    read = last_read()
    config = read.config || Config.empty()

    github =
      for %{"repository" => name} = item <- read.github["repositories"],
          (item["issues"] || 0) > 0,
          !item["archived"],
          Config.github_issues?(config, name),
          do: name

    linear =
      for entry <- config["repositories"], entry["linear_projects"] != [], do: entry["repository"]

    # A branch with a Linear number needs its ticket, also without a project in the file.
    by_number =
      for entry <- config["repositories"],
          tickets = read.local["tickets"][key(entry)],
          Enum.any?(tickets["work"] || %{}, fn {number, _} -> number =~ "-" end),
          do: entry["repository"]

    Enum.uniq_by(github ++ linear ++ by_number, &String.downcase/1)
  end

  @doc "The counts of GitHub for each repository of the workspace that is not archived."
  def on_github do
    read = last_read()
    local = for %{"repository" => "" <> name} <- read.local["repositories"], do: name
    listed = for entry <- (read.config || Config.empty())["repositories"], do: entry["repository"]
    names = MapSet.new(local ++ listed ++ sources(), &String.downcase/1)
    Enum.filter(read.github["repositories"], &(!&1["archived"] and key(&1) in names))
  end

  @doc "The local work of each repository, by ticket number. The names are in lower case."
  def local_work,
    do: Map.new(local_tickets(), fn {name, tickets} -> {name, tickets["work"] || %{}} end)

  def local_tickets, do: last_read().local["tickets"]

  def report do
    read = last_read()
    config = read.config || Config.empty()
    rows = rows(read.local["repositories"], read.github["repositories"], config)

    %{
      repositories: rows,
      totals: totals(rows),
      config: config,
      config_error: read.config_error,
      local_read_at: read.local_read_at,
      github_read_at: read.github_read_at
    }
  end

  @doc "Adds the repository, the local work, the pull requests, the place, and the step to its tickets."
  def with_progress(repository, tickets, local \\ local_tickets(), index \\ Pulls.index()) do
    local = local[String.downcase(repository)] || %{}

    for ticket <- tickets do
      numbers = Enum.map([ticket.number | ticket.aliases], &to_string/1)
      work = Enum.flat_map(numbers, &Map.get(local["work"] || %{}, &1, []))
      pulls = Pulls.of(ticket, repository, index)
      place = place(pulls, numbers, local)

      Map.merge(Map.from_struct(ticket), %{
        repository: repository,
        work: work,
        pulls: pulls,
        place: place,
        fetched_at: time(local["fetched_at"]),
        step: Progress.at(ticket.board_status, work, place)
      })
    end
  end

  # With no merged pull request, the commits that name the ticket decide.
  defp place(pulls, numbers, local) do
    merged = for %{state: :merged, place: place} <- pulls, do: place

    if merged != [] do
      Map.put(Flow.slowest(merged), :from, :pulls)
    else
      stages = local["flow"] || [%{"name" => "main", "kind" => "main"}]
      names = for number <- numbers, name = local["named"][number], do: Flow.place(stages, name)

      with %{} = place <- names |> Enum.filter(& &1) |> Enum.max_by(& &1.index, fn -> nil end),
           do: Map.put(place, :from, :commits)
    end
  end

  @doc "Each repository with a clone here, and the folder of its first clone."
  def clones do
    repositories = last_read().local["repositories"]

    for %{"repository" => "" <> name} = item <- repositories, !item["submodule"], reduce: %{} do
      clones -> Map.put_new(clones, name, clone(name, repositories))
    end
  end

  @doc """
  One folder for each repository, as `{name, folder}`. A submodule is there only when the
  repository has no clone. Without a GitHub remote, the name is the path.
  """
  def folders do
    root = Application.fetch_env!(:koba, :workspace)

    last_read().local["repositories"]
    |> Enum.sort_by(&(&1["submodule"] == true))
    |> Enum.uniq_by(&(key(&1) || {:path, &1["path"]}))
    |> Enum.map(&{&1["repository"] || &1["path"], Path.join(root, &1["path"])})
  end

  @doc "The default branch: from the file, or as the clone knows it."
  def default_branch(repository, directory, config \\ config()),
    do: Config.default_branch(config, repository) || Local.default(directory)

  @doc "The folder of a repository on this computer, or nil."
  def clone(repository, repositories \\ last_read().local["repositories"]) do
    found =
      Enum.find(repositories, &(key(&1) == String.downcase(repository) and !&1["submodule"]))

    found && Path.join(Application.fetch_env!(:koba, :workspace), found["path"])
  end

  defp scan do
    config = config()
    root = Application.fetch_env!(:koba, :workspace)
    repositories = Local.scan(root, config["skip_folders"])

    teams = config["linear"]["teams"]
    listed = Enum.map(config["repositories"], & &1["repository"])
    names = Enum.uniq_by(sources() ++ listed, &String.downcase/1)

    tickets =
      for repository <- names, directory = clone(repository, repositories), into: %{} do
        stages = Flow.stages(config, repository, default_branch(repository, directory, config))
        stages = Local.stages(directory, stages)
        pulls = Pulls.merged_in(repository)

        {String.downcase(repository),
         %{
           "flow" => stages,
           "work" => Local.ticket_work(directory, teams, stages, pulls),
           "named" => Local.named(directory, stages, teams),
           "facts" => Local.facts(directory, stages, pulls),
           "fetched_at" => Local.fetched_at(directory)
         }}
      end

    %{repositories: repositories, tickets: tickets}
  end

  defp read_github do
    Enum.reduce_while(owners(config()), {:ok, []}, fn owner, {:ok, all} ->
      case Koba.GitHub.Client.repositories(owner) do
        {:ok, repositories} -> {:cont, {:ok, all ++ repositories}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp rows(local, github, config) do
    counts = Map.new(github, &{key(&1), &1})
    cloned = MapSet.new(local, &key/1)
    root = Enum.find(local, &(&1["path"] == "."))

    # Other owners can have many repositories that are not a part of the workspace.
    cloud =
      for item <- github,
          root && owner(item) == owner(root),
          key(item) not in cloned,
          do: item

    listed = cloned |> MapSet.union(MapSet.new(cloud, &key/1))
    parent = root && "."

    named =
      for entry <- config["repositories"],
          key(entry) not in listed,
          do: counts[key(entry)] || %{"repository" => entry["repository"]}

    remote =
      for item <- cloud ++ named, do: row(%{"path" => nil, "parent" => parent}, item, config)

    (Enum.map(local, &row(&1, counts[key(&1)], config)) ++ remote)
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

  defp row(local, github, config) do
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
      linear_projects: if(repository, do: Config.linear_projects(config, repository), else: []),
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
