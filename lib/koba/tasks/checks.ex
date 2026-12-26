defmodule Koba.Tasks.Checks do
  @moduledoc """
  Runs `mise` tasks of a repository in Koba's own copy of its default branch. It does not
  touch the clone of the owner.
  """

  alias Koba.Command

  @timeout 20 * 60
  @kept_output 6_000

  @doc """
  Gives the new commits since a time and the result of each check, with text keys.

  Options: `:folder` for the copies, and `:url` for the source.
  """
  def run(repository, checks, since, options \\ []) do
    folder = Path.join(options[:folder] || folder(), String.replace(repository, "/", "--"))
    url = options[:url] || "https://github.com/#{repository}.git"

    with :ok <- copy(folder, url),
         {:ok, own} <- own_tasks(folder, checks) do
      checks = Enum.filter(checks, &(&1 in own))
      if checks != [], do: packages(folder)

      %{
        "repository" => repository,
        "commits" => commits(folder, since),
        "results" => Enum.map(checks, &check(folder, &1))
      }
    else
      {:error, message} -> %{"repository" => repository, "error" => message}
    end
  end

  def folder, do: Path.join(to_string(:filename.basedir(:user_cache, "koba")), "checks")

  @doc "Removes color codes, and text that looks like a key."
  def clean(output) do
    output
    |> String.replace(~r/\e\[[0-9;?]*[A-Za-z]/, "")
    |> String.replace(
      ~r/(gh[pousr]_|github_pat_|lin_api_|sk-|xox[abprs]-|AKIA|eyJ)[\w.-]{12,}/,
      "[removed]"
    )
    |> String.replace(
      ~r/((?:token|secret|password|api_?key|authorization)["']?\s*[:=]\s*)(?:bearer\s+)?\S{8,}/i,
      "\\1[removed]"
    )
    |> String.replace(~r{(://[^/\s:]+:)[^@\s]+@}, "\\1[removed]@")
    |> String.trim()
  end

  # The settings of the owner can change an https address to ssh, which asks for a key.
  @git_env [
    {"GIT_CONFIG_GLOBAL", "/dev/null"},
    {"GIT_TERMINAL_PROMPT", "0"},
    {"GIT_LFS_SKIP_SMUDGE", "1"}
  ]

  defp copy(folder, url) do
    File.mkdir_p!(folder)
    token = for name <- ~w(GITHUB_TOKEN GH_TOKEN), value = System.get_env(name), do: {name, value}
    login = ~w(-c credential.helper= -c) ++ ["credential.helper=!gh auth git-credential"]

    fetch =
      login ++
        ~w(fetch --quiet --force --no-tags --depth 200 origin +HEAD:refs/remotes/origin/main)

    steps = [
      {~w(init --quiet), []},
      {["config", "remote.origin.url", url], []},
      {fetch, token},
      {~w(checkout --quiet --force -B main refs/remotes/origin/main), []},
      # Ignored files stay, because they are the dependencies of the last run.
      {~w(clean --quiet -d --force), []}
    ]

    Enum.reduce_while(steps, :ok, fn {arguments, env}, :ok ->
      case git(folder, arguments, env) do
        {_, 0} ->
          {:cont, :ok}

        {output, _} ->
          {:halt, {:error, "The copy failed: " <> String.slice(clean(output), 0, 300)}}
      end
    end)
  end

  defp git(folder, arguments, env \\ []) do
    Command.run(["git", "-c", "core.hooksPath=/dev/null" | arguments],
      cd: folder,
      env: @git_env ++ env,
      timeout: 600
    )
  end

  defp commits(folder, since) do
    arguments = ["log", "-50", "--since=#{DateTime.to_iso8601(since)}", "--format=%h %cs %s"]

    case git(folder, arguments) do
      {output, 0} -> output |> clean() |> String.split("\n", trim: true)
      _ -> []
    end
  end

  defp own_tasks(_folder, []), do: {:ok, []}

  # A task of a folder above, or of the user, is not a task of the repository. The list goes
  # to a file, because a warning of mise can be in the output.
  defp own_tasks(folder, _checks) do
    file = Path.join(System.tmp_dir!(), "koba-tasks-#{System.unique_integer([:positive])}.json")
    script = ~s(mise tasks ls --json > "$1")

    try do
      with {_, 0} <- mise(folder, ["sh", "-c", script, "sh", file], 120),
           {:ok, text} <- File.read(file),
           {:ok, tasks} <- Jason.decode(text) do
        root = real(folder) <> "/"

        {:ok,
         for(%{"name" => name, "source" => source} <- tasks, inside?(source, root), do: name)}
      else
        {output, _} when is_binary(output) ->
          {:error, "mise failed: " <> String.slice(clean(output), 0, 300)}

        _ ->
          {:error, "mise gave no list of tasks"}
      end
    after
      File.rm(file)
    end
  end

  defp inside?(source, root), do: String.starts_with?(real(source), root)

  # On macOS, /var is a link to /private/var.
  defp real("/private/var/" <> rest), do: "/var/" <> rest
  defp real(path), do: path

  # A new copy has no packages, and most checks expect them. An error here is not the
  # result: the check then says what is missing.
  defp packages(folder) do
    with {files, 0} <- git(folder, ~w(ls-files -- mix.exs */mix.exs pubspec.yaml */pubspec.yaml)) do
      for file <- String.split(files, "\n", trim: true) do
        directory = Path.join(folder, Path.dirname(file))
        mise(folder, ["mise", "exec", "--" | get(folder, file)], 300, directory)
      end
    end
  end

  defp get(folder, file) do
    cond do
      Path.basename(file) == "mix.exs" -> ~w(mix deps.get)
      File.read!(Path.join(folder, file)) =~ ~r/sdk:\s*flutter/ -> ~w(flutter pub get)
      true -> ~w(dart pub get)
    end
  end

  defp check(folder, name) do
    started = System.monotonic_time(:second)
    {output, status} = mise(folder, ["mise", "run", name], @timeout)

    %{
      "name" => name,
      "state" => if(status == 0, do: "passed", else: "failed"),
      "status" => status,
      "seconds" => System.monotonic_time(:second) - started,
      "output" => output |> clean() |> String.slice(-@kept_output..-1//1)
    }
  end

  defp mise(folder, command, timeout, directory \\ nil) do
    Command.run(command,
      cd: directory || folder,
      timeout: timeout,
      env: [{"MISE_TRUSTED_CONFIG_PATHS", folder}, {"MISE_YES", "1"}, {"NO_COLOR", "1"}]
    )
  end
end
