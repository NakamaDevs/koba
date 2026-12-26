defmodule Mix.Tasks.Koba.Setup do
  @shortdoc "Finds the trackers of each repository and writes koba.json"

  @moduledoc """
  Looks at the workspace, GitHub, and Linear, and writes `koba.json`.

      mix koba.setup --dry-run
      mix koba.setup

  A value that is in the file does not change, except `submodules`. The task
  prints what it could not find, so you can correct the file by hand.

  With a repository, it shows what it found, with the source of each value, and
  asks if it is right. You can correct a value, add a file, or ask an agent to
  correct it. Only the answer `yes` writes the file.

      mix koba.setup --repository example/app --dry-run
      mix koba.setup --repository example/app
  """
  use Mix.Task

  alias Koba.{Config, Setup, Workspace}
  alias Koba.Linear.Client
  alias Koba.Setup.{Draft, Proposal}

  @help """
  yes                 save it in koba.json
  no                  stop, and save nothing
  change FIELD VALUE  correct one value by hand, for example: change default_branch dev
  path FILE           read a file of the repository that says these values
  ask WORDS           ask an agent for a correction in plain words\
  """

  @impl true
  def run(arguments) do
    {options, []} =
      OptionParser.parse!(arguments, strict: [dry_run: :boolean, repository: :string])

    Mix.Task.run("app.config")
    {:ok, _} = Application.ensure_all_started(:req)

    path = Workspace.config_path()
    before = File.read(path)

    config =
      case Config.load(path) do
        {:ok, config} -> config
        {:error, message} -> Mix.raise(message)
      end

    if repository = options[:repository],
      do: one(repository, config, {path, before}, options),
      else: all(config, path, options)
  end

  defp all(config, path, options) do
    result = Setup.merge(config, find(config))
    print(result)

    if options[:dry_run] do
      Mix.shell().info("\nDry run: #{path} did not change.")
    else
      File.write!(path, Config.encode(result.config))
      Mix.shell().info("\nWrote #{path}. Read it, and correct each value that is wrong.")
    end
  end

  defp one(repository, config, file, options) do
    if !(repository =~ ~r{\A[\w.-]+/[\w.-]+\z}),
      do: Mix.raise("Write the repository as owner/name")

    found = find(config, &(String.downcase(&1) == String.downcase(repository)))

    # The same order as in the full setup.
    name = repository |> String.split("/") |> List.last() |> String.downcase()

    clone =
      found.repositories
      |> Enum.reject(& &1["submodule"])
      |> Enum.filter(&(String.downcase(&1["repository"] || "") == String.downcase(repository)))
      |> Enum.min_by(
        &{String.downcase(Path.basename(&1["path"])) != name, String.length(&1["path"])},
        fn -> nil end
      )

    path = (Config.find(config, repository) || %{})["path"] || clone["path"]
    directory = path && Path.join(Application.fetch_env!(:koba, :workspace), path)
    directory = if directory && File.dir?(directory), do: directory
    key = [key: Client.key(config["linear"]["workspace"] || found.workspace)]

    read = fn projects ->
      %{
        github: Koba.GitHub.Client.statuses(repository),
        linear: Client.states(Enum.map(projects, & &1["id"]), key)
      }
    end

    case Draft.new(config, found, repository, directory, read) do
      {:ok, draft} -> review(draft, file, options)
      {:error, message} -> Mix.raise(message)
    end
  end

  @doc false
  def review(draft, file, options \\ []) do
    show(draft)

    if options[:dry_run],
      do: Mix.shell().info("\nDry run: nothing changed."),
      else: prompt(draft, file, options[:ask] || (&Proposal.ask/2))
  end

  defp prompt(draft, file, ask) do
    answer = Mix.shell().prompt("\nIs this right? (yes, no, change, path, ask, or help)")

    words =
      if is_binary(answer), do: String.split(String.trim(answer), ~r/\s+/, parts: 2), else: []

    case words do
      # Not `y`: a person can type it for a proposal that failed.
      ["yes"] ->
        save(draft, file)

      ["help"] ->
        Mix.shell().info(@help <> "\nThe fields: #{Enum.join(Draft.fields(), ", ")}")
        prompt(draft, file, ask)

      ["change", rest] ->
        [field | value] = String.split(rest, ~r/\s+/, parts: 2)
        draft |> Draft.change(field, Enum.join(value)) |> next(draft, file, ask)

      ["path", path] ->
        draft |> Draft.change("path", path) |> next(draft, file, ask)

      ["ask", words] ->
        Mix.shell().info("The agent reads the repository. This can take some minutes.")
        draft |> ask.(words) |> proposal(draft) |> next(draft, file, ask)

      stop when stop in [[], [""], ["no"], ["n"]] ->
        Mix.shell().info("Nothing changed.")

      _ ->
        next(
          {:error, "Write yes, no, change FIELD VALUE, path FILE, or ask WORDS"},
          draft,
          file,
          ask
        )
    end
  end

  defp next({:ok, new}, _draft, file, ask) do
    show(new)
    prompt(new, file, ask)
  end

  defp next({:error, message}, draft, file, ask) do
    Mix.shell().error(message)
    prompt(draft, file, ask)
  end

  defp next(:same, draft, file, ask), do: prompt(draft, file, ask)

  defp proposal({:error, _message} = error, _draft), do: error

  defp proposal({:ok, new, summary, _cost}, draft) do
    {:ok, old_config} = Draft.config(draft)
    {:ok, new_config} = Draft.config(new)
    Mix.shell().info("\nThe agent says: #{printable(summary)}")

    case Draft.difference(old_config, new_config) do
      [] ->
        Mix.shell().info("It proposes no change.")
        :same

      lines ->
        Mix.shell().info(Enum.join(["It proposes:" | lines], "\n"))
        if Mix.shell().yes?("Accept this proposal?", default: :no), do: {:ok, new}, else: :same
    end
  end

  # Text of a model must not send a command to the terminal.
  defp printable(text), do: String.replace(text, ~r/[^\P{C}\n]/u, "")

  defp save(draft, {path, before}) do
    {:ok, config} = Draft.config(draft)

    cond do
      File.read(path) != before ->
        Mix.raise(
          "#{path} changed after this command read it, so nothing was written. Try again."
        )

      config == draft.config ->
        Mix.shell().info("#{path} has these values already.")

      true ->
        Mix.shell().info(Enum.join(["" | Draft.difference(draft.config, config)], "\n"))
        File.write!(path, Config.encode(config))
        Mix.shell().info("\nWrote #{path}.")
    end
  end

  defp show(draft) do
    Mix.shell().info("\n#{draft.repository}: this is what I found.\n")

    for row <- Draft.rows(draft) do
      [first | more] = String.split(row.value || "not found", "\n")
      source = if row.source, do: "  (#{row.source})"
      label = row.field |> String.replace("_", " ") |> String.pad_trailing(16)
      Mix.shell().info(printable("  #{label}#{first}#{source}"))
      for line <- more, do: Mix.shell().info(printable("  #{String.pad_trailing("", 16)}#{line}"))

      if row.other,
        do:
          Mix.shell().info(printable("  #{String.pad_trailing("", 16)}Koba found: #{row.other}"))
    end
  end

  # `related?` says for which repositories Koba looks for relations.
  defp find(config, related? \\ fn _name -> true end) do
    root = Application.fetch_env!(:koba, :workspace)
    owners = Workspace.owners(config)
    Mix.shell().info("Reading #{root}, GitHub, and Linear")
    repositories = Workspace.Local.scan(root, config["skip_folders"])

    github =
      Enum.flat_map(owners, fn owner ->
        case Koba.GitHub.Client.repositories(owner) do
          {:ok, found} -> found
          {:error, reason} -> Mix.raise("GitHub, #{owner}: #{inspect(reason)}")
        end
      end)

    linear = linear(config["linear"]["workspace"])

    clones =
      for %{"repository" => name, "submodule" => false} = item when name != nil <- repositories,
          do: item

    names = Enum.uniq(Enum.map(clones, & &1["repository"]))

    related =
      for clone <- clones,
          related?.(clone["repository"]),
          found = Setup.related(Path.join(root, clone["path"]), clone["repository"], names),
          found != [],
          into: %{},
          do: {clone["repository"], found}

    Map.merge(linear, %{
      repositories: repositories,
      github: github,
      owners: owners,
      related: related
    })
  end

  defp linear(workspace) do
    case Client.workspace(key: Client.key(workspace)) do
      {:ok, found} ->
        found

      {:error, :no_linear_key} ->
        Mix.shell().info("No LINEAR_API_KEY: Linear is not read.")
        %{workspace: nil, teams: [], projects: []}

      {:error, reason} ->
        Mix.raise("Linear: #{inspect(reason)}")
    end
  end

  defp print(result) do
    entries = result.config["repositories"]
    linear = Enum.count(entries, &(&1["linear_projects"] != []))
    Mix.shell().info("#{length(entries)} repositories, #{linear} with a Linear project.")
    list("Added", result.added)
    list("No open GitHub issue and no Linear project", result.no_tracker)
    list("Linear projects with no repository", Enum.map(result.no_repository, & &1["name"]))

    list(
      "A Linear project fits, but the file does not have it",
      Enum.map(result.suggestions, fn {repository, name} -> "#{repository}: #{name}" end)
    )
  end

  defp list(_title, []), do: :ok
  defp list(title, items), do: Mix.shell().info("\n#{title}:\n  " <> Enum.join(items, "\n  "))
end
