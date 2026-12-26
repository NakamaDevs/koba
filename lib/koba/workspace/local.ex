defmodule Koba.Workspace.Local do
  @moduledoc """
  Reads the Git repositories of a folder.

  It changes nothing: it does not fetch, and `--no-optional-locks` stops Git
  from a refresh of the index. All maps have text keys, because they go to JSON.
  """

  @max_depth 5
  @skip ~w(node_modules deps _build build target vendor Pods venv DerivedData tmp)
  @days 30

  @doc "The days that the activity covers, the oldest first."
  def days, do: Enum.map((@days - 1)..0//-1, &Date.add(Date.utc_today(), -&1))

  @doc "`skip` has folders, relative to the root, that are not a part of the workspace."
  def scan(root, skip \\ []) do
    found = walk(root, ".", 0, skip)
    paths = Enum.map(found, &elem(&1, 0))
    meta = meta(root)

    parallel(found, fn {path, kind} ->
      directory = Path.join(root, path)
      repository = directory |> git(~w(config --get remote.origin.url)) |> repository()

      %{
        "path" => path,
        "parent" => parent(path, paths),
        "repository" => repository,
        "submodule" => kind == :submodule,
        "meta" => repository != nil and String.downcase(repository) in meta,
        "linear" => linear(directory),
        "linear_id" => linear_id(directory),
        "worktrees" => length(worktrees(directory)) - 1,
        "last_commit_at" => presence(git(directory, ~w(log -1 --branches HEAD --format=%cI))),
        "commits" => commits(directory)
      }
    end)
  end

  @doc """
  The work on this computer for each ticket number, from names such as
  `feat/GH-7-example`, or `feat/APP-7-example` when `teams` has `"APP"`. A folder name counts only when its worktree has no branch.

  A commit that a stage or a merged pull request has is not local work. `pulls` are
  the merged ones, with `branch` and `head`.
  """
  def ticket_work(directory, teams \\ [], stages \\ nil, pulls \\ []) do
    stages = stages || stages(directory)
    [_main | worktrees] = worktrees(directory)
    checked_out = Enum.map(worktrees, & &1.branch)

    branches =
      for branch <- lines(git(directory, ~w[for-each-ref refs/heads --format=%(refname:short)])),
          branch not in checked_out,
          do: %{branch: branch, folder: nil, ref: branch}

    (worktrees ++ branches)
    |> Enum.filter(&number(&1, teams))
    |> parallel(fn item ->
      {to_string(number(item, teams)),
       %{
         "branch" => item.branch,
         "folder" => item.folder && Path.relative_to(item.folder, Path.expand(directory)),
         "commits" => missing(directory, stages, item, pulls) || 0,
         "changes" =>
           if(item.folder, do: length(lines(git(item.folder, ~w(status --porcelain)))), else: 0)
       }}
    end)
    |> Enum.reject(fn {_, work} -> work["folder"] == nil and work["commits"] == 0 end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The number of commits of a branch that no stage and no merged pull request has,
  or nil when Git gives no answer.
  """
  def missing(_directory, [], _item, _pulls), do: nil

  def missing(directory, stages, %{ref: ref, branch: branch}, pulls) do
    with {:ok, own} <- commits(directory, [ref, "--not" | Enum.map(stages, &revision/1)]),
         {:ok, own} <- without_copies(directory, stages, ref, own) do
      pulls
      |> Enum.filter(&(&1["branch"] == branch))
      |> Enum.reduce(own, &without_pull(directory, ref, &1, &2))
      |> MapSet.size()
    end
  end

  # `git cherry` finds a commit that a stage has with a different SHA.
  defp without_copies(directory, stages, ref, own) do
    stages
    |> Enum.filter(&(&1["kind"] in ["branch", "main"]))
    |> Enum.reduce_while({:ok, own}, fn stage, {:ok, own} ->
      with false <- Enum.empty?(own),
           {:ok, text} <- run(directory, ["cherry", revision(stage), ref]) do
        new = for "+ " <> sha <- lines(text), into: MapSet.new(), do: sha
        {:cont, {:ok, MapSet.intersection(own, new)}}
      else
        true -> {:halt, {:ok, own}}
        nil -> {:halt, nil}
      end
    end)
  end

  # The clone can miss the last commit of the pull request. Then nothing changes.
  defp without_pull(directory, ref, pull, own) do
    with false <- Enum.empty?(own),
         {:ok, after_pull} <- commits(directory, [ref, "--not", pull["head"]]) do
      MapSet.intersection(own, after_pull)
    else
      _ -> own
    end
  end

  defp commits(directory, arguments) do
    with {:ok, text} <- run(directory, ["rev-list" | arguments]),
         do: {:ok, MapSet.new(lines(text))}
  end

  @doc "The stages that this clone has. Without a flow, that is the default branch."
  def stages(directory, stages \\ nil) do
    (stages || [%{"name" => default(directory), "kind" => "main"}])
    |> Enum.filter(&(git(directory, ["for-each-ref", "--count=1", reference(&1)]) != ""))
  end

  @doc "The name of the default branch, for example `main`."
  def default(directory), do: directory |> base() |> String.replace_prefix("origin/", "")

  defp reference(%{"kind" => "production", "name" => name}), do: "refs/tags/#{name}"
  defp reference(%{"name" => name}), do: "refs/remotes/origin/#{name}"

  defp revision(stage) do
    if stage["name"] =~ "*", do: "--glob=#{reference(stage)}", else: reference(stage)
  end

  @doc "The time of the last fetch in this clone or in one of its worktrees, or nil."
  def fetched_at(directory) do
    folder = git(directory, ~w(rev-parse --path-format=absolute --git-common-dir))

    times =
      for file <- [folder <> "/FETCH_HEAD" | Path.wildcard(folder <> "/worktrees/*/FETCH_HEAD")],
          {:ok, %{mtime: time}} <- [File.stat(file, time: :posix)],
          do: time

    if times != [], do: times |> Enum.max() |> DateTime.from_unix!() |> DateTime.to_iso8601()
  end

  @doc "The default branch on the server, as this clone knows it."
  def base(directory), do: head(directory) || "origin/main"

  @doc "The same, or nil when this clone does not know it. For example `origin/main`."
  def head(directory),
    do: presence(git(directory, ~w(symbolic-ref -q --short refs/remotes/origin/HEAD)))

  @doc """
  The most frequent form of the last 300 branches that name a ticket, such as
  `{type}/{ticket}-{title}`, with their count and the count of all of them. Or nil.
  """
  def branch_names(directory, teams, types) do
    refs = ~w[for-each-ref --sort=-committerdate --count=300 --format=%(refname)
      refs/heads refs/remotes/origin]

    directory
    |> git(refs)
    |> lines()
    |> Enum.map(&String.replace(&1, ~r{\Arefs/(heads|remotes/origin)/}, ""))
    |> Enum.uniq()
    |> Enum.map(&form(&1, teams, types))
    |> most()
  end

  defp form(branch, teams, types) do
    keys = Enum.join(["GH" | teams], "|")

    case Regex.run(~r/\A(.*?)(?<![a-z\d])(?:#{keys})-\d+(?:([-_\/]).+)?\z/i, branch) do
      [_, before | rest] ->
        before =
          if String.trim_trailing(before, "/") in types and String.ends_with?(before, "/"),
            do: "{type}/",
            else: before

        before <> "{ticket}" <> if(rest == [], do: "", else: hd(rest) <> "{title}")

      nil ->
        nil
    end
  end

  @doc "The folder that has the most worktrees, relative to the clone, with the counts. Or nil."
  def worktree_folder(directory) do
    [main | worktrees] = worktrees(directory)
    beside = Path.dirname(main.folder)

    worktrees
    |> Enum.map(fn %{folder: folder} ->
      parent = Path.dirname(folder)

      cond do
        String.starts_with?(parent, main.folder <> "/") -> Path.relative_to(parent, main.folder)
        String.starts_with?(parent, beside <> "/") -> "../" <> Path.relative_to(parent, beside)
        true -> nil
      end
    end)
    |> most()
  end

  # Of two forms with the same count, the first one wins: it has the newest branch.
  defp most(items) do
    found = Enum.reject(items, &is_nil/1)
    counts = Enum.frequencies(found)

    with [_ | _] <- found do
      best = found |> Enum.uniq() |> Enum.max_by(&counts[&1])
      {best, counts[best], length(found)}
    else
      [] -> nil
    end
  end

  @doc """
  The farthest stage with a commit that names a ticket, with `Refs #7` or
  `Fixes APP-7`. For Linear, the first line of a commit can also name one, for
  example `(APP-7)`.
  """
  def named(directory, stages, teams) do
    for stage <- stages,
        text = git(directory, ["log", revision(stage), "--format=subject: %s%n%b"]),
        number <- numbers(text, teams),
        into: %{},
        do: {number, stage["name"]}
  end

  @doc "The tickets that the message of one commit names, with the same rules."
  def tickets(message, teams), do: numbers("subject: " <> message, teams)

  defp numbers(text, teams), do: named_github(text) ++ named_linear(text, teams)

  @doc """
  What Git says about the merged pull requests of the last 100 days:

  - `merged`: the farthest stage of each merge commit and last commit
  - `gone`: the numbers whose merge commit is not in the target branch any more
  - `lost`: `"1>2"` when pull request 2 took the branch, but not the work of 1
  - `unread`: the numbers whose last commit this clone does not have
  """
  def facts(_directory, _stages, []),
    do: %{"merged" => %{}, "gone" => [], "lost" => [], "unread" => []}

  def facts(directory, stages, pulls) do
    known = pulls |> Enum.flat_map(&[&1["merge_commit"], &1["head"]]) |> MapSet.new()
    has = Map.new(stages, &{&1["name"], recent(directory, revision(&1)) || MapSet.new()})
    next = parallel(next(pulls), &{&1, recent(directory, &1["head"])})

    %{
      "merged" =>
        for(
          %{"name" => name} <- stages,
          sha <- has[name],
          sha in known,
          into: %{},
          do: {sha, name}
        ),
      "gone" => gone(directory, stages, has, pulls),
      "lost" =>
        for({pull, commits} <- next, commits != nil, lost <- lost(pull, commits, pulls), do: lost),
      "unread" => for({pull, nil} <- next, do: pull["number"])
    }
  end

  defp recent(directory, revision) do
    with {:ok, text} <- run(directory, ["rev-list", "--since=100 days ago", revision]),
         do: MapSet.new(lines(text))
  end

  # The pull requests that took the work of an earlier one to the next branch.
  defp next(pulls) do
    bases = MapSet.new(pulls, & &1["base"])
    sources = pulls |> Enum.reject(& &1["fork"]) |> Enum.frequencies_by(& &1["branch"])

    Enum.filter(pulls, fn pull ->
      !pull["fork"] and (pull["branch"] in bases or sources[pull["branch"]] > 1)
    end)
  end

  defp lost(next, commits, pulls) do
    for pull <- pulls,
        pull["number"] != next["number"],
        pull["merged_at"] <= next["merged_at"],
        sha = work(pull, next["branch"]),
        sha not in commits,
        do: "#{pull["number"]}>#{next["number"]}"
  end

  defp work(%{"base" => branch} = pull, branch), do: pull["merge_commit"]
  defp work(%{"branch" => branch, "fork" => false} = pull, branch), do: pull["head"]
  defp work(_pull, _branch), do: nil

  # A clone that is older than the merge cannot say that the work is gone.
  defp gone(directory, stages, has, pulls) do
    for %{"kind" => kind, "name" => name} = stage <- stages,
        kind in ["branch", "main"],
        updated = updated_at(directory, reference(stage)),
        pull <- pulls,
        pull["base"] == name,
        pull["merge_commit"] not in has[name],
        {:ok, merged_at, _} = DateTime.from_iso8601(pull["merged_at"]),
        DateTime.to_unix(merged_at) < updated,
        do: pull["number"]
  end

  # The reflog has the time when this clone got the branch. Without one, the date of
  # its last commit is the earliest time that it can be.
  defp updated_at(directory, reference) do
    reflog = git(directory, ["log", "-g", "-1", "--date=unix", "--format=%gd", reference])

    case Regex.run(~r/@\{(\d+)\}$/, reflog) do
      [_, time] ->
        String.to_integer(time)

      nil ->
        directory |> git(["log", "-1", "--format=%ct", reference]) |> String.to_integer()
    end
  end

  defp named_github(text) do
    for [number] <-
          Regex.scan(~r/\b(?:Refs|Fixes|Closes) #(\d+)/, text, capture: :all_but_first),
        uniq: true,
        do: number
  end

  defp named_linear(_text, []), do: []

  defp named_linear(text, teams) do
    issue = "(?:#{Enum.join(teams, "|")})-\\d+"
    named = ~r/^subject: .*$|\b(?:Refs|Fixes|Closes|Resolves):? #{issue}\b/im

    for [line] <- Regex.scan(named, text),
        [number] <- Regex.scan(~r/(?<![a-z\d])#{issue}\b/i, line),
        uniq: true do
      String.upcase(number)
    end
  end

  @doc "The ticket number in a branch, or in a folder that has no branch."
  def number(%{branch: branch, folder: folder}, teams) do
    keys = Enum.join(["GH" | teams], "|")

    case Regex.run(~r/(?<![a-z\d])(#{keys})-(\d+)/i, branch || Path.basename(folder)) do
      [_, key, number] ->
        if String.upcase(key) == "GH",
          do: String.to_integer(number),
          else: String.upcase(key) <> "-" <> number

      nil ->
        nil
    end
  end

  defp walk(root, path, depth, skip) do
    directory = Path.join(root, path)

    case kind(directory) do
      :worktree -> []
      nil -> children(root, path, depth, skip)
      kind -> [{path, kind} | children(root, path, depth, skip)]
    end
  end

  defp children(_root, _path, @max_depth, _skip), do: []

  defp children(root, path, depth, skip) do
    case File.ls(Path.join(root, path)) do
      {:ok, names} ->
        for name <- Enum.sort(names),
            not String.starts_with?(name, "."),
            name not in @skip,
            child = if(path == ".", do: name, else: Path.join(path, name)),
            child not in skip,
            match?({:ok, %{type: :directory}}, File.lstat(Path.join(root, child))),
            found <- walk(root, child, depth + 1, skip),
            do: found

      {:error, _} ->
        []
    end
  end

  # In a worktree and in a submodule, `.git` is a file that names the real folder.
  defp kind(directory) do
    git = Path.join(directory, ".git")

    cond do
      File.dir?(git) -> :repository
      not File.exists?(git) -> nil
      File.read!(git) =~ ~r{/modules/(?!.*/worktrees/)} -> :submodule
      true -> :worktree
    end
  end

  defp parent(".", _paths), do: nil

  defp parent(path, paths) do
    above = Enum.filter(paths, &(&1 != path and String.starts_with?(path, &1 <> "/")))
    Enum.max_by(above, &String.length/1, fn -> if "." in paths, do: ".", else: nil end)
  end

  defp meta(root) do
    with {:ok, text} <- File.read(Path.join(root, ".meta")),
         {:ok, %{"projects" => projects}} <- Jason.decode(text) do
      for url <- Map.values(projects), name = repository(url), do: String.downcase(name)
    else
      _ -> []
    end
  end

  # The two forms in use: `team` and `project`, and `linear_team` with an ID only.
  defp linear(directory) do
    with {:ok, text} <- File.read(Path.join(directory, ".nakama/repository.toml")),
         [_, team] <- Regex.run(~r/^(?:linear_)?team\s*=\s*"([^"]+)"/m, text) do
      case Regex.run(~r/^project\s*=\s*"([^"]+)"/m, text) do
        [_, project] -> "#{team} / #{project}"
        nil -> team
      end
    else
      _ -> nil
    end
  end

  defp linear_id(directory) do
    with {:ok, text} <- File.read(Path.join(directory, ".nakama/repository.toml")),
         [_, id] <- Regex.run(~r/^(?:linear_)?project_id\s*=\s*"([^"]+)"/m, text) do
      id
    else
      _ -> nil
    end
  end

  defp repository(url) do
    case Regex.run(~r{github\.com[:/]([\w.-]+/[\w.-]+?)(?:\.git)?/?$}, url) do
      [_, name] -> name
      nil -> nil
    end
  end

  defp commits(directory) do
    since = "--since=#{hd(days())}T00:00:00Z"

    directory
    |> git(["log", "--branches", since, "--date=format-local:%Y-%m-%d", "--format=%cd"])
    |> lines()
    |> Enum.frequencies()
  end

  defp worktrees(directory) do
    for block <- String.split(git(directory, ~w(worktree list --porcelain)), "\n\n", trim: true) do
      fields =
        Map.new(lines(block), fn line ->
          case String.split(line, " ", parts: 2) do
            [key, value] -> {key, value}
            [key] -> {key, ""}
          end
        end)

      branch = fields["branch"] && String.replace_prefix(fields["branch"], "refs/heads/", "")
      %{folder: fields["worktree"], branch: branch, ref: branch || fields["HEAD"]}
    end
  end

  # An error gives no text: a new repository has no commit, and that is normal.
  defp git(directory, arguments) do
    case run(directory, arguments) do
      {:ok, text} -> text
      nil -> ""
    end
  end

  defp run(directory, arguments) do
    case System.cmd("git", ["--no-optional-locks", "-C", directory | arguments],
           stderr_to_stdout: true,
           env: [{"TZ", "UTC"}]
         ) do
      {output, 0} -> {:ok, String.trim_trailing(output)}
      {_error, _status} -> nil
    end
  end

  defp lines(text), do: String.split(text, "\n", trim: true)
  defp presence(""), do: nil
  defp presence(text), do: text

  defp parallel(items, fun) do
    items
    |> Task.async_stream(fun, max_concurrency: 8, timeout: 60_000)
    |> Enum.map(fn {:ok, result} -> result end)
  end
end
