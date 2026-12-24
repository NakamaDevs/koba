defmodule Mix.Tasks.Koba.Setup do
  @shortdoc "Finds the trackers of each repository and writes koba.json"

  @moduledoc """
  Looks at the workspace, GitHub, and Linear, and writes `koba.json`.

      mix koba.setup --dry-run
      mix koba.setup

  A value that is in the file does not change, except `submodules`. The task
  prints what it could not find, so you can correct the file by hand.
  """
  use Mix.Task

  alias Koba.{Config, Setup, Workspace}
  alias Koba.Linear.Client

  @impl true
  def run(arguments) do
    {options, []} = OptionParser.parse!(arguments, strict: [dry_run: :boolean])
    Mix.Task.run("app.config")
    {:ok, _} = Application.ensure_all_started(:req)

    path = Workspace.config_path()

    config =
      case Config.load(path) do
        {:ok, config} -> config
        {:error, message} -> Mix.raise(message)
      end

    result = Setup.merge(config, find(config))
    print(result)

    if options[:dry_run] do
      Mix.shell().info("\nDry run: #{path} did not change.")
    else
      File.write!(path, Config.encode(result.config))
      Mix.shell().info("\nWrote #{path}. Read it, and correct each value that is wrong.")
    end
  end

  defp find(config) do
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
