defmodule Koba.Config do
  @moduledoc """
  The file that describes a workspace: the trackers of each repository, and the
  repositories that work together. See `docs/specs/k7-workspace-file.md`.

  The maps have text keys, because they go to JSON and to the database.
  """

  alias Koba.Tasks.Schedule
  alias Koba.Tickets.Progress
  alias Koba.Workspace.Local

  @empty %{
    "schema_version" => 1,
    "github_owners" => [],
    "linear" => %{"workspace" => nil, "teams" => [], "tickets" => "all", "statuses" => %{}},
    "flow" => nil,
    "skip_folders" => [],
    "tasks" => [],
    "discord" => nil,
    "repositories" => []
  }

  @task %{
    "id" => nil,
    "name" => nil,
    "schedule" => nil,
    "projects" => "started",
    "skip_projects" => [],
    "checks" => ["checks"],
    "only_changes" => false,
    "model" => "claude-opus-5-6",
    "prompt" => "Say what changed, what is at risk, and what is next."
  }

  @entry %{
    "path" => nil,
    "github_issues" => true,
    "flow" => nil,
    "linear_projects" => [],
    "submodules" => [],
    "related" => []
  }

  # The corrections of the owner. The file has only the ones that exist. See K22.
  @own %{
    "default_branch" => nil,
    "branch_names" => nil,
    "worktrees" => nil,
    "statuses" => %{},
    "sources" => []
  }
  @entry Map.merge(@entry, @own)

  @branch_names "{type}/{ticket}-{title}"
  @worktrees ".worktrees"

  # The order in the file.
  @order ~w(schema_version github_owners linear flow skip_folders tasks discord url guild threads repositories
    repository path github_issues linear_projects flow default_branch
    branch_names worktrees sources submodules related branches production_tag workspace teams tickets statuses id name why)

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
         :ok <- meanings("linear.statuses", linear["statuses"]),
         :ok <- tasks(map["tasks"] || []),
         :ok <- discord(map["discord"]),
         :ok <- entries(entries) do
      {:ok,
       @empty
       |> Map.merge(map)
       |> Map.merge(%{
         "linear" => linear,
         "tasks" => Enum.map(map["tasks"] || [], &Map.merge(@task, &1)),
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

  @doc "The default branch that the file gives, or nil."
  def default_branch(config, repository), do: value(config, repository, "default_branch")

  @doc "The form of the name of a new branch, with `{type}`, `{ticket}`, and `{title}`."
  def branch_names(config, repository),
    do: value(config, repository, "branch_names") || @branch_names

  @doc "The folder of new worktrees, relative to the clone."
  def worktrees(config, repository), do: value(config, repository, "worktrees") || @worktrees

  @doc "The meaning of each status that this repository has for itself."
  def statuses(config, repository), do: value(config, repository, "statuses") || %{}

  # A file that an older Koba saved in the database does not have the new fields.
  defp value(config, repository, field), do: (find(config, repository) || %{})[field]

  @doc "The name of a branch from its form."
  def branch(names, type, ticket, title) do
    names
    |> String.replace("{type}", type)
    |> String.replace("{ticket}", ticket)
    |> String.replace("{title}", title)
  end

  def encode(config) do
    entries =
      for entry <- config["repositories"] do
        @entry |> Map.merge(entry) |> Map.reject(fn {key, value} -> @own[key] == value end)
      end

    Jason.encode!(ordered(%{config | "repositories" => entries}), pretty: true) <> "\n"
  end

  # No flow, no task, and no Discord is the normal case, so the file does not name them.
  defp ordered(%{} = map) do
    map
    |> Map.reject(&(&1 in [{"flow", nil}, {"tasks", []}, {"discord", nil}]))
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
         :ok <- own(name, entry),
         :ok <- list("#{name}: submodules", entry["submodules"], &is_binary/1, "text"),
         do: list("#{name}: ", entry["related"], related?, {"related", ~s("repository")})
  end

  defp own(name, entry) do
    each(Map.keys(@own), fn field ->
      with {:error, message} <- check(field, entry[field]), do: {:error, "#{name}: #{message}"}
    end)
  end

  @doc "Whether a repository can have this value in one of the fields of K22."
  def check(field, nil) when field in ~w(default_branch branch_names worktrees), do: :ok

  def check("default_branch", value) do
    if branch?(value), do: :ok, else: {:error, "default_branch must be the name of a branch"}
  end

  def check("branch_names", value) do
    example = is_binary(value) && branch(value, "feat", "GH-7", "example")

    # Koba must find the ticket of the branch again.
    if example && branch?(example) && value =~ "{ticket}" &&
         Local.number(%{branch: example, folder: nil}, []) == 7,
       do: :ok,
       else:
         {:error,
          ~s(branch_names must be a name with {ticket}, and with {type} and {title} if you want, ) <>
            ~s(such as "#{@branch_names}")}
  end

  def check("worktrees", value) do
    if is_binary(value) and value =~ ~r{\A(\.\./)?[\w.][\w.-]*(/[\w.][\w.-]*)*\z} and
         not Enum.any?(
           Path.split(String.replace_prefix(value, "../", "")),
           &(&1 in ~w(. .. .git))
         ),
       do: :ok,
       else:
         {:error, ~s(worktrees must be a folder relative to the clone, such as "#{@worktrees}")}
  end

  def check("statuses", value), do: meanings("statuses", value)

  def check("sources", value) do
    path? =
      &(is_binary(&1) and &1 != "" and String.printable?(&1) and
          match?({:ok, _}, Path.safe_relative(&1)))

    list("sources", value, path?, "paths in the repository")
  end

  defp branch?(name) do
    is_binary(name) and name =~ ~r{\A(?![-/.])[\w./#+-]+(?<![/.])\z}u and
      not (name =~ ~r{\.\.|//|/\.|\.lock(/|\z)})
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

  defp tasks(tasks) when is_list(tasks) do
    ids = for %{"id" => id} <- tasks, do: id

    if ids == Enum.uniq(ids),
      do: each(Enum.with_index(tasks, 1), &task/1),
      else: {:error, "tasks: two tasks have the same id"}
  end

  defp tasks(_), do: {:error, "tasks must be a list"}

  defp task({%{"id" => id, "name" => name} = task, _index}) when is_binary(id) do
    task = Map.merge(@task, task)
    label = "tasks: #{id}"
    # A name of a check that starts with "-" would be an option of mise.
    check? = &(is_binary(&1) and &1 =~ ~r/\A[a-z0-9][\w:.-]*\z/i)

    with :ok <- fields(label, task, @task),
         :ok <- list("#{label}: skip_projects", task["skip_projects"], &is_binary/1, "text"),
         :ok <- list("#{label}: checks", task["checks"], check?, "names of mise tasks"),
         {:schedule, :ok} <- {:schedule, Schedule.validate(task["schedule"])} do
      cond do
        not (id =~ ~r/\A[a-z0-9][a-z0-9-]*\z/) or String.starts_with?(id, "read-") ->
          {:error, ~s(#{label}: id can have small letters, digits, and "-", without "read-")}

        not (is_binary(name) and name != "") ->
          {:error, "#{label}: name must be text"}

        task["projects"] not in ["started", "open"] ->
          {:error, ~s(#{label}: projects must be "started" or "open")}

        not is_boolean(task["only_changes"]) ->
          {:error, "#{label}: only_changes must be true or false"}

        not (is_binary(task["model"]) and task["model"] =~ ~r/\Aclaude-[\w.-]+\z/) ->
          {:error, ~s(#{label}: model must be a Claude model, such as "claude-opus-5-6")}

        not is_binary(task["prompt"]) ->
          {:error, "#{label}: prompt must be text"}

        true ->
          :ok
      end
    else
      {:schedule, {:error, message}} -> {:error, "#{label}: schedule #{message}"}
      error -> error
    end
  end

  defp task({_, index}), do: {:error, ~s(tasks: item #{index} needs "id" and "name")}

  defp discord(nil), do: :ok

  defp discord(%{"url" => url, "guild" => guild, "threads" => %{} = threads} = discord) do
    id? = &(is_binary(&1) and &1 =~ ~r/\A\d{5,25}\z/)

    with :ok <- fields("discord", discord, %{"url" => 1, "guild" => 1, "threads" => 1}) do
      cond do
        # The token goes to this address.
        not (is_binary(url) and url =~ ~r{\Ahttps://[\w.-]+(:\d+)?\z}) ->
          {:error, "discord.url must be an https address without a path"}

        not Enum.all?([guild | Map.values(threads)], id?) ->
          {:error, "discord: guild and threads need the numbers of Discord, as text"}

        true ->
          :ok
      end
    end
  end

  defp discord(_), do: {:error, ~s(discord needs "url", "guild", and "threads")}

  defp tickets(value) when value in ["all", "active"], do: :ok
  defp tickets(_), do: {:error, ~s(linear.tickets must be "all" or "active")}

  defp meanings(name, %{} = statuses) do
    each(Map.values(statuses), fn status ->
      if status in Progress.statuses(),
        do: :ok,
        else: {:error, "#{name}: #{inspect(status)} is not a status that Koba knows"}
    end)
  end

  defp meanings(name, _), do: {:error, "#{name} must be an object"}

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
