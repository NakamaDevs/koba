defmodule Koba.Tasks.Checks do
  @moduledoc """
  Runs `mise` tasks of a repository in Koba's own copy of its default branch. It does not
  touch the clone of the owner.
  """

  alias Koba.Command
  alias Koba.Tasks.{Catalog, Lanes, Trace}

  @timeout 20 * 60
  @kept_output 6_000

  @doc """
  Gives the new commits since a time and the result of each step, with text keys.

  The name `checks` means the steps that the repository defines (K13). `progress` gets the
  result each time that a step starts or ends.

  Options: `:folder` for the copies, and `:url` for the source.
  """
  def run(repository, checks, since, progress \\ fn _ -> :ok end, options \\ []) do
    folder = Path.join(options[:folder] || folder(), String.replace(repository, "/", "--"))
    url = options[:url] || "https://github.com/#{repository}.git"

    with :ok <- Lanes.run("network", fn -> traced_copy(repository, folder, url) end),
         {:ok, tasks} <- if(checks == [], do: {:ok, []}, else: Catalog.tasks(folder)) do
      steps = steps(checks, tasks)
      result = %{"repository" => repository, "commits" => commits(folder, since), "results" => []}

      # A repository with its own setup does not need this.
      if steps != [] and !Enum.any?(steps, &setup?/1), do: packages(folder)
      each(steps, result, repository, folder, progress)
    else
      {:error, message} -> %{"repository" => repository, "error" => message}
    end
  end

  @doc "The tasks that a review runs, in order."
  def steps(checks, tasks) do
    checks
    |> Enum.flat_map(fn
      "checks" -> contract(tasks)
      name -> [name]
    end)
    |> Enum.uniq()
    |> Enum.flat_map(fn name -> Enum.filter(tasks, &(&1["name"] == name)) end)
  end

  defp contract(tasks) do
    names = Enum.map(tasks, & &1["name"])
    all = Enum.find(tasks, &(&1["name"] == "checks"))
    text = if all, do: Enum.join([all["code"] | all["depends"]], "\n"), else: ""
    own = for [name] <- Regex.scan(~r/checks:[\w:.-]+/, text), name in names, do: name

    if own == [],
      do: Enum.take(Enum.filter(~w(checks verify:quick verify), &(&1 in names)), 1),
      else: own
  end

  defp each(steps, result, repository, folder, progress) do
    waiting =
      for step <- steps,
          do: %{"name" => step["name"], "code" => step["code"], "state" => "waiting"}

    steps
    |> Enum.with_index()
    |> Enum.reduce(%{result | "results" => waiting}, fn {step, index}, result ->
      if failed_setup?(result) do
        put(result, index, %{"state" => "skipped"})
      else
        progress.(result)

        Lanes.run("checks", fn ->
          progress.(put(result, index, %{"state" => "running"}))
          put(result, index, check(repository, folder, step["name"]))
        end)
      end
    end)
  end

  defp put(result, index, changes),
    do:
      Map.update!(
        result,
        "results",
        &List.update_at(&1, index, fn step -> Map.merge(step, changes) end)
      )

  defp setup?(step), do: step["name"] == "checks:setup"

  defp failed_setup?(result),
    do: Enum.any?(result["results"], &(setup?(&1) and &1["state"] == "failed"))

  @doc "What Koba does for this step, as text for the page."
  def code do
    """
    # In #{String.replace_prefix(folder(), System.user_home!(), "~")}/<owner>--<repository>
    git fetch --depth 200 https://github.com/<owner>/<repository>.git HEAD
    git checkout --force -B main refs/remotes/origin/main
    git clean -d --force

    # For each step that "checks" of the repository names, one by one, #{div(@timeout, 60)} minutes at most:
    nice -n 10 mise run checks:<step>

    # Without "checks", the first of these that the repository has:
    mise run verify:quick
    mise run verify
    """
  end

  def folder, do: Path.join(to_string(:filename.basedir(:user_cache, "koba")), "checks")

  @doc "Removes color codes, and text that looks like a key."
  def clean(output) do
    output
    # The database does not accept this character.
    |> String.replace("\0", "")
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

  def short(output), do: output |> clean() |> String.slice(0, 300)

  # The settings of the owner can change an https address to ssh, which asks for a key.
  @git_env [
    {"GIT_CONFIG_GLOBAL", "/dev/null"},
    {"GIT_TERMINAL_PROMPT", "0"},
    {"GIT_LFS_SKIP_SMUDGE", "1"}
  ]

  defp traced_copy(repository, folder, url) do
    Trace.span("copy", "Get " <> repository, fn _ ->
      case copy(folder, url) do
        :ok -> {:ok, []}
        {:error, message} = error -> {error, state: "failed", log: message}
      end
    end)
  end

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
          {:halt, {:error, "The copy failed: " <> short(output)}}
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

  # A new copy has no packages, and most checks expect them. An error here is not the
  # result: the check then says what is missing.
  defp packages(folder) do
    with {files, 0} <- git(folder, ~w(ls-files -- mix.exs */mix.exs pubspec.yaml */pubspec.yaml)) do
      for file <- String.split(files, "\n", trim: true) do
        directory = Path.join(folder, Path.dirname(file))
        command = get(folder, file)

        Lanes.run("network", fn ->
          Trace.span("packages", Enum.join(command, " ") <> " for " <> file, fn _ ->
            {output, status} = mise(folder, ["mise", "exec", "--" | command], 300, directory)
            {:ok, state: if(status == 0, do: "done", else: "failed"), log: output}
          end)
        end)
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

  defp check(repository, folder, name) do
    Trace.span("check", name, "#{repository} #{name}", fn log ->
      started = System.monotonic_time(:second)
      command = ["mise", "run", name]
      {output, status} = mise(folder, command, @timeout, nil, log)

      result = %{
        "state" => if(status == 0, do: "passed", else: "failed"),
        "status" => status,
        "seconds" => System.monotonic_time(:second) - started,
        "output" => output |> clean() |> String.slice(-@kept_output..-1//1)
      }

      state = if status == 0, do: "done", else: "failed"
      {result, state: state, log: output, attributes: %{"exit status" => status}}
    end)
  end

  @doc false
  def mise(folder, command, timeout, directory \\ nil, progress \\ nil) do
    # The other programs of the owner go first.
    Command.run(["nice", "-n", "10" | command],
      cd: directory || folder,
      timeout: timeout,
      progress: progress,
      env: [{"MISE_TRUSTED_CONFIG_PATHS", folder}, {"MISE_YES", "1"}, {"NO_COLOR", "1"}]
    )
  end
end
