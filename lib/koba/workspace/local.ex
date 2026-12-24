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
  """
  def ticket_work(directory, teams \\ []) do
    [_main | worktrees] = worktrees(directory)
    checked_out = Enum.map(worktrees, & &1.branch)
    base = base(directory)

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
         "commits" => new_commits(directory, base, item.ref),
         "changes" =>
           if(item.folder, do: length(lines(git(item.folder, ~w(status --porcelain)))), else: 0)
       }}
    end)
    |> Enum.reject(fn {_, work} -> work["folder"] == nil and work["commits"] == 0 end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc "The default branch on the server, as this clone knows it."
  def base(directory) do
    presence(git(directory, ~w(symbolic-ref -q --short refs/remotes/origin/HEAD))) ||
      "origin/main"
  end

  @doc """
  The tickets that a commit in main names with `Refs #7` or `Fixes APP-7`. For
  Linear, the first line of a commit can also name one, for example `(APP-7)`.
  """
  def main_tickets(directory, teams \\ []) do
    text = git(directory, ["log", base(directory), "--format=subject: %s%n%b"])

    github =
      for [number] <-
            Regex.scan(~r/\b(?:Refs|Fixes|Closes) #(\d+)/, text, capture: :all_but_first),
          uniq: true,
          do: String.to_integer(number)

    Enum.sort(github) ++ main_linear(text, teams)
  end

  defp main_linear(_text, []), do: []

  defp main_linear(text, teams) do
    issue = "(?:#{Enum.join(teams, "|")})-\\d+"
    named = ~r/^subject: .*$|\b(?:Refs|Fixes|Closes|Resolves):? #{issue}\b/im

    for [line] <- Regex.scan(named, text),
        [number] <- Regex.scan(~r/(?<![a-z\d])#{issue}\b/i, line),
        uniq: true do
      String.upcase(number)
    end
    |> Enum.sort()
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

  # `git cherry` skips a commit that main has with a different SHA.
  defp new_commits(directory, base, ref) do
    directory
    |> git(["cherry", base, ref])
    |> lines()
    |> Enum.count(&String.starts_with?(&1, "+"))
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
    case System.cmd("git", ["--no-optional-locks", "-C", directory | arguments],
           stderr_to_stdout: true,
           env: [{"TZ", "UTC"}]
         ) do
      {output, 0} -> String.trim_trailing(output)
      {_error, _status} -> ""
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
