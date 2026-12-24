defmodule Koba.Trackers do
  @moduledoc "Brings the tickets of GitHub and Linear together for each repository."

  alias Koba.{Config, Linear}

  @doc "All open Linear issues of the workspace, for each repository. One read serves all."
  def linear(config, work) do
    projects =
      for entry <- config["repositories"], project <- entry["linear_projects"], do: project["id"]

    with {:ok, found} <-
           Linear.Client.open(Enum.uniq(projects), config["linear"]["statuses"], key(config)),
         do: {:ok, assign(found, config, work)}
  end

  @doc "The closed Linear issues with these numbers."
  def closed([], _config), do: {:ok, []}
  def closed(numbers, config), do: Linear.Client.closed(numbers, key(config))

  @doc """
  Gives each issue to its repositories. When a project has more than one, local
  work and linked pull requests decide, and then the order in the file.
  """
  def assign(found, config, work) do
    owners =
      for entry <- config["repositories"], project <- entry["linear_projects"], reduce: %{} do
        all ->
          name = String.downcase(entry["repository"])
          Map.update(all, project["id"], [name], &(&1 ++ [name]))
      end

    pairs =
      for %{issue: issue, project: project, pulls: pulls} <- found,
          name <- repositories(owners[project] || [], issue, pulls, work),
          do: {name, issue}

    Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))
  end

  defp repositories([_, _ | _] = names, issue, pulls, work) do
    numbers = [issue.number | issue.aliases]

    case Enum.filter(names, &(&1 in pulls or Enum.any?(numbers, fn n -> work[&1][n] end))) do
      [] -> [hd(names)]
      active -> active
    end
  end

  defp repositories(names, _issue, _pulls, _work), do: names

  @doc """
  The tickets of one repository, and its release tags. `linear` is the result of `linear/2`.
  """
  def read(repository, config, linear, github \\ &Koba.GitHub.Client.read/1) do
    with {:ok, found} <- linear_issues(repository, config, linear),
         {:ok, %{issues: issues, tags: tags}} <- github.(repository) do
      issues = if Config.github_issues?(config, repository), do: issues, else: []
      {:ok, %{issues: issues ++ found, tags: tags}}
    end
  end

  # An error must not look like "no tickets". A missing key is not an error of a
  # read: the page says it, and the GitHub issues still load.
  defp linear_issues(repository, config, linear) do
    case {Config.linear_projects(config, repository), linear} do
      {[], _} -> {:ok, []}
      {_, {:error, :no_linear_key}} -> {:ok, []}
      {_, {:ok, issues}} -> {:ok, issues[String.downcase(repository)] || []}
      {_, error} -> error
    end
  end

  @doc "Whether the file has Linear projects and there is no key to read them."
  def key_missing?(config) do
    Enum.any?(config["repositories"], &(&1["linear_projects"] != [])) and key(config)[:key] == nil
  end

  defp key(config), do: [key: Linear.Client.key(config["linear"]["workspace"])]
end
