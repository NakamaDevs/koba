defmodule Koba.Setup.Draft do
  @moduledoc """
  The configuration of one repository before the owner accepts it: what Koba found, and what
  the owner says. See `docs/specs/k22-repository-setup.md`.

  `own` has the values of the owner, from `koba.json` or from this session. They always win.
  """

  alias Koba.{Config, Setup}
  alias Koba.Linear.Client
  alias Koba.Setup.Files
  alias Koba.Tickets.Progress
  alias Koba.Workspace.Local

  defstruct [
    :repository,
    :directory,
    :config,
    :found,
    :read,
    :base,
    :values,
    :statuses,
    own: %{},
    new: MapSet.new()
  ]

  @fields ~w(tracker project default_branch branch_names worktrees statuses)
  @types ~w(feat fix docs refactor test build ci chore perf style revert)

  def fields, do: @fields

  @doc """
  `found` is as in `Koba.Setup.merge/2`. `read` gets the Linear projects and gives the
  statuses of the trackers: `%{github: result, linear: result}`.
  """
  def new(config, found, repository, directory, read) do
    entry = Config.find(config, repository)

    own =
      Map.reject(entry || %{}, fn {key, value} ->
        key in ~w(default_branch branch_names worktrees statuses sources) and
          value in [nil, [], %{}]
      end)

    draft =
      detect(%__MODULE__{
        repository: (entry && entry["repository"]) || repository,
        directory: directory,
        config: config,
        found: found,
        read: read,
        own: own
      })

    if entry || draft.base,
      do: {:ok, draft},
      else: {:error, "Koba found no clone and no ticket of #{repository} in this workspace"}
  end

  ## What Koba finds

  defp detect(draft) do
    files = Files.read(draft.directory, draft.own["sources"] || [])
    others = Enum.reject(draft.config["repositories"], &same?(&1, draft.repository))

    found = %{
      draft.found
      | repositories: Enum.map(draft.found.repositories, &named(&1, draft, files))
    }

    merged = Setup.merge(%{draft.config | "repositories" => others}, found)
    base = Config.find(merged.config, draft.repository)

    draft = %{
      draft
      | base: base,
        values: %{
          "tracker" => tracker(base, draft, files),
          "project" => project(base, files),
          "default_branch" => usable("default_branch", files) || git_branch(draft.directory),
          "branch_names" => usable("branch_names", files) || git_names(draft, files),
          "worktrees" => usable("worktrees", files) || git_worktrees(draft.directory)
        }
    }

    read = draft.read.(projects(draft))
    # The board does not count when the tickets are only in Linear.
    %{draft | statuses: if(github?(draft), do: read, else: %{read | github: {:ok, []}})}
  end

  # The files name the project, and then `Koba.Setup.merge/2` finds it in Linear.
  defp named(item, draft, files) do
    if item["repository"] && same?(item, draft.repository) do
      linear = value(files, "project") || value(files, "team")
      Map.merge(item, %{"linear" => linear, "linear_id" => value(files, "project_id")})
    else
      item
    end
  end

  defp value(files, key), do: with({value, _path} <- files[key], do: value)

  defp tracker(nil, _draft, _files), do: nil

  defp tracker(base, draft, files) do
    issues =
      Enum.find_value(draft.found.github, 0, &(same?(&1, draft.repository) && &1["issues"])) || 0

    case {base["linear_projects"], base["github_issues"]} do
      {[], _} ->
        note = if missing = missing(files), do: missing, else: "GitHub, open issues: #{issues}"
        {"github", note}

      {_, false} ->
        {"linear", source(files)}

      {_, true} ->
        {"both", "#{source(files)}, and GitHub, open issues: #{issues}"}
    end
  end

  defp project(nil, _files), do: nil

  defp project(%{"linear_projects" => []}, files),
    do: with("" <> note <- missing(files), do: {nil, note})

  defp project(%{"linear_projects" => projects}, files), do: {projects, source(files)}

  defp missing(files) do
    with {name, path} <- files["project"] || files["project_id"] || files["team"],
         do: "#{path} names #{name}, but Linear did not give this project"
  end

  defp source(files) do
    case files["project_id"] || files["project"] do
      {_name, path} -> "#{path}, and Linear"
      nil -> "Linear"
    end
  end

  defp usable(field, files) do
    with {value, path} <- files[field] do
      case Config.check(field, value) do
        :ok -> {value, path}
        {:error, _} -> {nil, "#{path} has a value that Koba cannot use"}
      end
    end
  end

  defp git_branch(nil), do: nil

  defp git_branch(directory) do
    with "origin/" <> name <- Local.head(directory), do: {name, "Git, origin/HEAD"}
  end

  defp git_names(%{directory: nil}, _files), do: nil

  defp git_names(draft, files) do
    teams = [value(files, "team") | draft.config["linear"]["teams"] ++ draft.found.teams]
    teams = for "" <> team <- teams, team =~ ~r/\A\w+\z/, uniq: true, do: team

    with {names, count, all} <- Local.branch_names(draft.directory, teams, @types),
         do: checked("branch_names", names, "Git, #{count} of #{all} branches with a ticket")
  end

  defp git_worktrees(nil), do: nil

  defp git_worktrees(directory) do
    with {folder, count, all} <- Local.worktree_folder(directory),
         do: checked("worktrees", folder, "Git, #{count} of #{all} worktrees")
  end

  defp checked(field, value, source),
    do: if(Config.check(field, value) == :ok, do: {value, source})

  ## What the owner sees

  @doc "One row for each field: its value as text, its source, and a different value that Koba found."
  def rows(draft) do
    for field <- @fields do
      {value, source} = row(field, draft)
      %{field: field, value: value, source: source, other: other(field, draft)}
    end
  end

  defp row("statuses", draft) do
    lines = meanings(draft) ++ errors(draft)
    {if(lines == [], do: nil, else: Enum.join(lines, "\n")), nil}
  end

  defp row(field, draft) do
    case {own(field, draft), draft.values[field]} do
      {nil, nil} ->
        {nil, default(field)}

      {nil, {nil, note}} ->
        {nil, Enum.join([note, default(field)] |> Enum.reject(&is_nil/1), ". ")}

      {nil, {value, source}} ->
        {text(field, value), source}

      {value, _} ->
        {text(field, value), own_source(field, draft)}
    end
  end

  defp default("default_branch"), do: "Koba uses main"
  defp default("branch_names"), do: "Koba uses #{Config.branch_names(Config.empty(), "")}"
  defp default("worktrees"), do: "Koba uses #{Config.worktrees(Config.empty(), "")}"
  defp default(_), do: nil

  defp own_source(field, draft),
    do: if(field in draft.new, do: "you, not saved yet", else: "koba.json")

  defp own("tracker", %{own: %{"github_issues" => github?} = own}) do
    case {own["linear_projects"], github?} do
      {[], true} -> "github"
      {_, true} -> "both"
      {_, false} -> "linear"
    end
  end

  defp own("tracker", _draft), do: nil
  defp own("project", draft), do: draft.own["linear_projects"]
  defp own(field, draft), do: draft.own[field]

  defp other(field, draft) do
    with {value, source} when value != nil <- draft.values[field],
         mine when mine != nil <- own(field, draft),
         true <- text(field, mine) != text(field, value),
         do: "#{text(field, value)} (#{source})",
         else: (_ -> nil)
  end

  defp text("project", []), do: "none"
  defp text("project", projects), do: Enum.map_join(projects, ", ", & &1["name"])
  defp text("tracker", "github"), do: "GitHub issues"
  defp text("tracker", "linear"), do: "Linear"
  defp text("tracker", "both"), do: "Linear and GitHub issues"
  defp text(_field, value), do: value

  defp meanings(draft) do
    own = draft.own["statuses"] || %{}
    all = draft.config["linear"]["statuses"]

    github =
      for name <- known(draft.statuses.github) do
        cond do
          own[name] -> {name, "#{own[name]} (#{own_source("statuses", draft)})"}
          name in Progress.statuses() -> {name, :same}
          true -> {name, "Koba does not know it"}
        end
      end

    linear =
      for %{"name" => name} = state <- known(draft.statuses.linear) do
        meaning = Client.meaning(state, Map.merge(all, own))

        source =
          cond do
            own[name] -> own_source("statuses", draft)
            all[name] -> "koba.json, for all repositories"
            String.downcase(meaning) == String.downcase(name) -> :same
            true -> "the type in Linear"
          end

        {name, if(source == :same, do: :same, else: "#{meaning} (#{source})")}
      end

    read = github ++ linear
    seen = Enum.map(read, &elem(&1, 0))

    unread =
      for {name, meaning} <- own, name not in seen do
        {name, "#{meaning} (#{own_source("statuses", draft)}, no tracker has this name)"}
      end

    {same, other} = Enum.uniq(read ++ unread) |> Enum.split_with(&(elem(&1, 1) == :same))
    names = Enum.map_join(same, ", ", &elem(&1, 0))

    for({name, text} <- other, do: "#{name} = #{text}") ++
      if(same == [], do: [], else: ["The same name in Koba: #{names}"])
  end

  defp known({:ok, items}), do: items
  defp known(_), do: []

  defp errors(draft) do
    for {name, {:error, reason}} <- [
          {"GitHub", draft.statuses.github},
          {"Linear", draft.statuses.linear}
        ],
        do: "#{name}: Koba could not read the statuses, #{reason(reason)}"
  end

  defp reason(:no_linear_key), do: "there is no LINEAR_API_KEY"
  defp reason({:graphql, messages}), do: Enum.join(messages, " ")
  defp reason(reason), do: inspect(reason)

  ## What the owner changes

  @doc """
  Changes one field, with the words of the owner or of the agent. `found` goes back to the
  value that Koba finds. An error changes nothing.
  """
  def change(draft, field, text) do
    with {:ok, own} <- own(draft, field, String.trim(text)) do
      new = %{draft | own: own, new: MapSet.put(draft.new, field)}

      with {:ok, _config} <- config(new) do
        # Only these two change what Koba finds or which trackers it asks.
        if field in ~w(path project tracker), do: {:ok, detect(new)}, else: {:ok, new}
      end
    end
  end

  defp own(_draft, field, "") when field in ["path" | @fields],
    do: {:error, "Write a value for #{field}"}

  defp own(draft, "path", path) do
    cond do
      !draft.directory ->
        {:error, "There is no clone of #{draft.repository} here"}

      path == "found" ->
        {:ok, Map.delete(draft.own, "sources")}

      true ->
        with {:ok, _text} <- Files.text(draft.directory, path),
             do: {:ok, Map.update(draft.own, "sources", [path], &Enum.uniq(&1 ++ [path]))}
    end
  end

  defp own(%{base: nil}, field, "found") when field in ~w(tracker project),
    do: {:error, "Koba found no #{field}"}

  defp own(draft, field, "found") when field in ~w(tracker project),
    do: {:ok, Map.drop(draft.own, ~w(github_issues linear_projects))}

  defp own(draft, field, "found") when field in @fields, do: {:ok, Map.delete(draft.own, field)}

  defp own(draft, "tracker", text) do
    case {String.downcase(text), projects(draft)} do
      {"github", _} -> trackers(draft, true, [])
      {name, []} when name in ~w(linear both) -> {:error, "First change the project"}
      {"linear", projects} -> trackers(draft, false, projects)
      {"both", projects} -> trackers(draft, true, projects)
      _ -> {:error, "tracker must be github, linear, or both"}
    end
  end

  defp own(draft, "project", "none"), do: trackers(draft, true, [])

  defp own(draft, "project", text) do
    known = Enum.uniq_by(draft.found.projects ++ projects(draft), & &1["id"])

    text
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reduce_while([], fn word, all ->
      same = &(&1["id"] == word or String.downcase(&1["name"]) == String.downcase(word))

      case Enum.filter(known, same) do
        [project] -> {:cont, all ++ [Map.take(project, ~w(id name))]}
        [] -> {:halt, {:error, "Linear did not give a project with the name or ID #{word}"}}
        _ -> {:halt, {:error, "More than one project has the name #{word}. Write its ID"}}
      end
    end)
    |> case do
      {:error, _} = error -> error
      projects -> trackers(draft, github?(draft), Enum.uniq(projects))
    end
  end

  defp own(draft, "statuses", text) do
    text
    |> String.split(";", trim: true)
    |> Enum.reduce_while(draft.own["statuses"] || %{}, fn part, all ->
      case part |> String.split("=") |> Enum.map(&String.trim/1) do
        [name, "found"] when name != "" -> {:cont, Map.delete(all, name)}
        [name, meaning] when name != "" -> {:cont, Map.put(all, name, meaning)}
        _ -> {:halt, {:error, "Write statuses as: Their name = Koba name; Other = Koba name"}}
      end
    end)
    |> case do
      {:error, _} = error -> error
      statuses -> {:ok, Map.put(draft.own, "statuses", statuses)}
    end
  end

  defp own(draft, field, text) when field in @fields, do: {:ok, Map.put(draft.own, field, text)}

  defp own(_draft, field, _text),
    do: {:error, "Koba does not know #{field}. Use #{Enum.join(@fields, ", ")}"}

  defp trackers(draft, github?, projects),
    do: {:ok, Map.merge(draft.own, %{"github_issues" => github?, "linear_projects" => projects})}

  @doc "The Linear projects of the repository in this draft."
  def projects(draft),
    do: draft.own["linear_projects"] || (draft.base && draft.base["linear_projects"]) || []

  defp github?(draft) do
    case draft.own["github_issues"] do
      nil -> draft.base == nil or draft.base["github_issues"]
      own -> own
    end
  end

  ## What Koba saves

  @doc "The full configuration with this draft, or the error of a value."
  def config(draft) do
    entry =
      (draft.base || %{})
      |> Map.merge(useful(draft))
      |> Map.merge(draft.own)
      |> Map.put("repository", draft.repository)

    others = Enum.reject(draft.config["repositories"], &same?(&1, draft.repository))

    entries =
      if Config.find(draft.config, draft.repository),
        do:
          Enum.map(
            draft.config["repositories"],
            &if(same?(&1, draft.repository), do: entry, else: &1)
          ),
        else: Enum.sort_by([entry | others], &String.downcase(&1["repository"]))

    draft.found
    |> filled(draft.config)
    |> Map.put("repositories", entries)
    |> Config.normalize()
  end

  # The first setup of a workspace also needs its owners and its teams.
  defp filled(found, config),
    do: Setup.merge(%{config | "repositories" => []}, %{found | repositories: []}).config

  # A value that Koba uses by itself does not go to the file.
  defp useful(draft) do
    git = with {name, _} <- draft.directory && git_branch(draft.directory), do: name

    used = %{
      "default_branch" => git || "main",
      "branch_names" => Config.branch_names(Config.empty(), ""),
      "worktrees" => Config.worktrees(Config.empty(), "")
    }

    for {field, usual} <- used,
        {value, _source} when value not in [nil, usual] <- [draft.values[field]],
        into: %{},
        do: {field, value}
  end

  @doc "The lines that change between two configurations, with `-` and `+`."
  def difference(old, new) do
    [old, new] = for config <- [old, new], do: config |> Config.encode() |> String.split("\n")

    for {kind, lines} when kind != :eq <- List.myers_difference(old, new), line <- lines do
      if(kind == :del, do: "- ", else: "+ ") <> line
    end
  end

  defp same?(item, repository),
    do: String.downcase(item["repository"] || "") == String.downcase(repository)
end
