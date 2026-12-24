defmodule Koba.Cleanup.Disk do
  @moduledoc """
  Reads what tickets left on this computer. It removes nothing.

  A value is nil when Git or the system gives no answer. A clean-up can use this
  data, so an error must not look like "nothing to lose".
  """

  @build ~w(.dart_tool .gradle build _build deps node_modules Pods target DerivedData)

  @doc "Each worktree and each branch of a repository, but not the main worktree."
  def items(directory, used \\ used_folders()) do
    [main | worktrees] = worktrees(directory)
    base = Koba.Workspace.Local.base(directory)
    checked_out = Enum.map([main | worktrees], & &1.branch)

    branches =
      for branch <- branches(directory),
          branch not in [String.replace_prefix(base, "origin/", "") | checked_out],
          do: %{branch: branch, folder: nil, ref: branch}

    (worktrees ++ branches)
    # Four at a time: the disk has other work to do.
    |> Task.async_stream(&item(directory, main.folder, base, &1, used),
      max_concurrency: 4,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, item} -> item end)
  end

  @doc "The caches from the configuration that exist, and the Docker volumes of the repositories."
  def shared(caches, repositories) do
    folders =
      for {name, path} <- caches, folder = Path.expand(path), File.dir?(folder) do
        %{"name" => name, "path" => path, "kb" => size([folder])}
      end

    folders ++ volumes(Enum.map(repositories, &(&1 |> String.split("/") |> List.last())))
  end

  defp item(directory, root, base, %{folder: folder} = found, used) do
    %{
      "number" => number(found),
      "branch" => found.branch,
      "folder" => folder && Path.relative_to(folder, root),
      "commits" => commits(directory, base, found.ref),
      "changes" => if(folder, do: changes(folder), else: 0),
      "in_use" => if(folder, do: used?(folder, used), else: false),
      "kb" => if(folder, do: size([folder]), else: 0),
      "build_kb" => if(folder, do: build_size(folder), else: 0)
    }
  end

  defp number(%{branch: branch, folder: folder}) do
    case Regex.run(~r/\bGH-(\d+)/i, branch || Path.basename(folder)) do
      [_, number] -> String.to_integer(number)
      nil -> nil
    end
  end

  # `git cherry` skips a commit that main has with a different SHA.
  defp commits(directory, base, ref) do
    with {:ok, text} <- git(directory, ["cherry", base, ref]),
         do: text |> lines() |> Enum.count(&String.starts_with?(&1, "+"))
  end

  # Without a valid .git file, Git answers for the repository above the folder.
  defp changes(folder) do
    with {:ok, ^folder} <- git(folder, ~w(rev-parse --show-toplevel)),
         {:ok, text} <- git(folder, ~w(status --porcelain --untracked-files=all)) do
      length(lines(text))
    else
      _ -> nil
    end
  end

  defp used?(_folder, nil), do: nil

  defp used?(folder, used),
    do: Enum.any?(used, &(&1 == folder or String.starts_with?(&1, folder <> "/")))

  # The working folder of each program of this user.
  defp used_folders do
    {text, _status} = System.cmd("lsof", ~w(-a -d cwd -Fn), stderr_to_stdout: true)
    folders = for "n" <> path <- lines(text), do: path
    if folders == [], do: nil, else: folders
  rescue
    ErlangError -> nil
  end

  defp size(folders) do
    {text, _status} = System.cmd("du", ["-sk" | folders], stderr_to_stdout: true)
    sum(text)
  end

  defp build_size(folder) do
    names = @build |> Enum.flat_map(&["-o", "-name", &1]) |> tl()

    {text, _status} =
      System.cmd(
        "find",
        [folder, "-type", "d", "("] ++ names ++ ~w[) -prune -exec du -sk {} +],
        stderr_to_stdout: true
      )

    sum(text)
  end

  defp sum(text) do
    for line <- lines(text), [_, kb] <- [Regex.run(~r/^(\d+)\t/, line)], reduce: 0 do
      total -> total + String.to_integer(kb)
    end
  end

  def volume_name(volume) do
    case number(%{branch: volume, folder: nil}) do
      nil -> "Docker volume"
      number -> "Docker volume of ##{number}"
    end
  end

  defp volumes(names) do
    case System.cmd("docker", ~w(volume ls --format {{.Name}}), stderr_to_stdout: true) do
      {text, 0} ->
        for volume <- lines(text),
            String.starts_with?(volume, Enum.flat_map(names, &[&1 <> "-", &1 <> "_"])),
            do: %{"name" => volume_name(volume), "path" => volume, "kb" => nil}

      _ ->
        []
    end
  rescue
    ErlangError -> []
  end

  defp branches(directory) do
    {:ok, text} = git(directory, ~w[for-each-ref refs/heads --format=%(refname:short)])
    lines(text)
  end

  defp worktrees(directory) do
    {:ok, text} = git(directory, ~w(worktree list --porcelain))

    for block <- String.split(text, "\n\n", trim: true) do
      field = fn name ->
        case Regex.run(~r/^#{name} (.+)$/m, block),
          do: (
            [_, value] -> value
            nil -> nil
          )
      end

      branch = field.("branch") && String.replace_prefix(field.("branch"), "refs/heads/", "")
      %{folder: field.("worktree"), branch: branch, ref: branch || field.("HEAD")}
    end
  end

  defp git(directory, arguments) do
    case System.cmd("git", ["--no-optional-locks", "-C", directory | arguments],
           stderr_to_stdout: true
         ) do
      {text, 0} -> {:ok, String.trim_trailing(text)}
      {_error, _status} -> nil
    end
  end

  defp lines(text), do: String.split(text, "\n", trim: true)
end
