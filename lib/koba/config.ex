defmodule Koba.Config do
  @moduledoc """
  The file that describes a workspace: the trackers of each repository, and the
  repositories that work together. See `docs/specs/k7-workspace-file.md`.

  The maps have text keys, because they go to JSON and to the database.
  """

  alias Koba.Tickets.Progress

  @empty %{
    "schema_version" => 1,
    "github_owners" => [],
    "linear" => %{"workspace" => nil, "teams" => [], "tickets" => "all", "statuses" => %{}},
    "flow" => nil,
    "skip_folders" => [],
    "repositories" => []
  }

  @entry %{
    "path" => nil,
    "github_issues" => true,
    "flow" => nil,
    "linear_projects" => [],
    "submodules" => [],
    "related" => []
  }

  # The order in the file.
  @order ~w(schema_version github_owners linear flow skip_folders repositories
    repository path github_issues linear_projects flow submodules related
    branches production_tag workspace teams tickets statuses id name why)

  def empty, do: @empty

  @doc "No file is not an error: Koba also works without one."
  def load(path) do
    with {:ok, text} <- File.read(path),
         {:ok, map} <- Jason.decode(text) do
      normalize(map)
    else
      {:error, :enoent} ->
        {:ok, @empty}

      {:error, %Jason.DecodeError{} = error} ->
        {:error, "koba.json is not valid JSON: #{Exception.message(error)}"}

      {:error, reason} ->
        {:error, "koba.json cannot be read: #{:file.format_error(reason)}"}
    end
  end

  @doc "Checks the values, and fills each one that is missing."
  def normalize(%{"schema_version" => 1} = map) do
    linear = Map.merge(@empty["linear"], map["linear"] || %{})
    entries = map["repositories"] || []

    with :ok <- fields("koba.json", map, @empty),
         :ok <- fields("linear", linear, @empty["linear"]),
         :ok <- list("github_owners", map["github_owners"] || [], &is_binary/1, "text"),
         :ok <- list("linear.teams", linear["teams"], &is_binary/1, "text"),
         :ok <- list("skip_folders", map["skip_folders"] || [], &is_binary/1, "text"),
         :ok <- flow("flow", map["flow"]),
         :ok <- tickets(linear["tickets"]),
         :ok <- statuses(linear["statuses"]),
         :ok <- entries(entries) do
      {:ok,
       @empty
       |> Map.merge(map)
       |> Map.merge(%{
         "linear" => linear,
         "repositories" => Enum.map(entries, &Map.merge(@entry, &1))
       })}
    end
  end

  def normalize(_map), do: {:error, "schema_version must be 1"}

  @doc "The entry of a repository, or nil. Names compare without case."
  def find(config, repository) do
    name = String.downcase(repository)
    Enum.find(config["repositories"], &(String.downcase(&1["repository"]) == name))
  end

  def github_issues?(config, repository) do
    case find(config, repository) do
      nil -> true
      entry -> entry["github_issues"]
    end
  end

  def linear_projects(config, repository),
    do: (find(config, repository) || @entry)["linear_projects"]

  def encode(config) do
    entries = Enum.map(config["repositories"], &Map.merge(@entry, &1))
    Jason.encode!(ordered(%{config | "repositories" => entries}), pretty: true) <> "\n"
  end

  # No flow is the normal case, so the file does not name it.
  defp ordered(%{} = map) do
    map
    |> Map.reject(&(&1 == {"flow", nil}))
    |> Enum.map(fn {key, value} -> {key, ordered(value)} end)
    |> Enum.sort_by(fn {key, _} -> {Enum.find_index(@order, &(&1 == key)), key} end)
    |> Jason.OrderedObject.new()
  end

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(value), do: value

  defp entries(entries) when is_list(entries) do
    numbered = Enum.with_index(entries, 1)

    with :ok <- each(numbered, &named/1),
         :ok <- unique(entries),
         do: each(entries, &entry/1)
  end

  defp entries(_), do: {:error, "repositories must be a list"}

  defp named({entry, index}) do
    if is_map(entry) and repository?(entry["repository"]),
      do: :ok,
      else: {:error, ~s(repositories: item #{index} needs "repository", as "owner/name")}
  end

  defp unique(entries) do
    names = Enum.map(entries, & &1["repository"])

    case names -- Enum.uniq_by(names, &String.downcase/1) do
      [] -> :ok
      [name | _] -> {:error, "repositories: #{name} is there twice"}
    end
  end

  defp entry(%{"repository" => name} = entry) do
    project? = &(is_map(&1) and is_binary(&1["id"]) and is_binary(&1["name"]))
    related? = &(is_map(&1) and repository?(&1["repository"]))
    entry = Map.merge(@entry, entry)

    with :ok <- fields(name, entry, Map.put(@entry, "repository", nil)),
         :ok <- boolean(name, entry["github_issues"]),
         :ok <- flow("#{name}: flow", entry["flow"]),
         :ok <-
           list(
             "#{name}: ",
             entry["linear_projects"],
             project?,
             {"linear_projects", ~s("id" and "name")}
           ),
         :ok <- list("#{name}: submodules", entry["submodules"], &is_binary/1, "text"),
         do: list("#{name}: ", entry["related"], related?, {"related", ~s("repository")})
  end

  defp boolean(_name, value) when is_boolean(value), do: :ok
  defp boolean(name, _value), do: {:error, "#{name}: github_issues must be true or false"}

  defp flow(_name, nil), do: :ok

  defp flow(name, %{} = flow) do
    branches = flow["branches"]
    text? = &(is_binary(&1) and &1 != "")

    with :ok <- fields(name, flow, %{"branches" => nil, "production_tag" => nil}) do
      cond do
        not (is_list(branches) and branches != [] and Enum.all?(branches, text?)) ->
          {:error, "#{name}: branches must name one or more branches"}

        List.last(branches) =~ "*" ->
          {:error, "#{name}: the last branch must be one branch, without *"}

        flow["production_tag"] != nil and not text?.(flow["production_tag"]) ->
          {:error, "#{name}: production_tag must be text"}

        true ->
          :ok
      end
    end
  end

  defp flow(name, _), do: {:error, "#{name} must be an object"}

  defp tickets(value) when value in ["all", "active"], do: :ok
  defp tickets(_), do: {:error, ~s(linear.tickets must be "all" or "active")}

  defp statuses(%{} = statuses) do
    each(Map.values(statuses), fn status ->
      if status in Progress.statuses(),
        do: :ok,
        else: {:error, "linear.statuses: #{inspect(status)} is not a status that Koba knows"}
    end)
  end

  defp statuses(_), do: {:error, "linear.statuses must be an object"}

  defp fields(name, map, known) do
    case Map.keys(map) -- Map.keys(known) do
      [] -> :ok
      [field | _] -> {:error, "#{name}: unknown field #{inspect(field)}"}
    end
  end

  defp list(name, items, valid?, need) do
    if is_list(items) and Enum.all?(items, valid?) do
      :ok
    else
      case need do
        {field, needs} -> {:error, "#{name}each item of #{field} needs #{needs}"}
        kind -> {:error, "#{name} must be a list of #{kind}"}
      end
    end
  end

  defp each(items, check) do
    Enum.find_value(items, :ok, fn item ->
      case check.(item) do
        :ok -> nil
        error -> error
      end
    end)
  end

  defp repository?(name), do: is_binary(name) and name =~ ~r{\A[\w.-]+/[\w.-]+\z}
end
