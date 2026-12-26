defmodule Koba.Setup do
  @moduledoc """
  Finds the trackers and the relations of each repository for `koba.json`.

  A value that the owner wrote does not change. See `mix koba.setup`, and
  `Koba.Setup.Draft` for one repository.
  """

  alias Koba.Config

  @packages ~w(pubspec.yaml mix.exs package.json Package.swift go.mod Cargo.toml Gemfile
    pyproject.toml requirements.txt docker-compose.yml docker-compose.yaml compose.yaml)

  @doc "`found` has what the disk, GitHub, and Linear say."
  def merge(config, found) do
    clones = Enum.reject(found.repositories, &(&1["submodule"] or &1["repository"] == nil))
    owners = if config["github_owners"] == [], do: found.owners, else: config["github_owners"]
    issues = Map.new(found.github, &{key(&1), &1["issues"] || 0})
    submodules = submodules(found.repositories)

    candidates = candidates(clones, found, owners)

    entries =
      for candidate <- candidates do
        projects = projects(candidate, found.projects)

        {candidate,
         %{
           "repository" => candidate["repository"],
           "path" => candidate["path"],
           "github_issues" => projects == [] or Map.get(issues, key(candidate), 0) > 0,
           "linear_projects" => projects,
           "submodules" => submodules[key(candidate)] || [],
           "related" => found.related[candidate["repository"]] || []
         }}
      end

    {old, new} =
      Enum.split_with(entries, fn {_, entry} -> Config.find(config, entry["repository"]) end)

    kept =
      for entry <- config["repositories"],
          do: %{entry | "submodules" => submodules[key(entry)] || []}

    new = Enum.map(new, &elem(&1, 1))
    all = Enum.sort_by(kept ++ new, &key/1)
    used = for entry <- all, project <- entry["linear_projects"], do: project["id"]
    linear = config["linear"]

    %{
      config: %{
        config
        | "github_owners" => owners,
          "linear" => %{
            linear
            | "workspace" => linear["workspace"] || found.workspace,
              "teams" => if(linear["teams"] == [], do: found.teams, else: linear["teams"])
          },
          "repositories" => all
      },
      added: Enum.map(new, & &1["repository"]),
      # A project that fits, but the owner's entry does not have it.
      suggestions:
        for(
          {_, entry} <- old,
          project <- entry["linear_projects"],
          project["id"] not in used,
          do: {entry["repository"], project["name"]}
        ),
      no_tracker:
        for(
          entry <- all,
          entry["linear_projects"] == [],
          Map.get(issues, key(entry), 0) == 0,
          do: entry["repository"]
        ),
      no_repository: Enum.reject(found.projects, &(&1["id"] in used))
    }
  end

  @doc "The repositories from `names` that the package files of a clone name."
  def related(directory, repository, names) do
    known = Map.new(names, &{String.downcase(&1), &1})
    owners = names |> Enum.map(&(&1 |> String.split("/") |> hd())) |> Enum.uniq()
    pattern = "(#{Enum.join(owners, "|")})/[A-Za-z0-9._-]+"
    files = Enum.map(@packages, &":(glob)**/#{&1}") ++ [":(glob).github/workflows/*"]

    {text, status} =
      System.cmd(
        "git",
        ~w(--no-optional-locks -C) ++
          [directory] ++ ~w(grep -I -o -i --no-color -E -e) ++ [pattern, "--" | files],
        stderr_to_stdout: true
      )

    lines = if status == 0, do: String.split(text, "\n", trim: true), else: []

    for line <- lines,
        [file, match] <- [String.split(line, ":", parts: 2)],
        name = known[match |> String.downcase() |> String.replace(~r/\.git$|\.$/, "")],
        String.downcase(name) != String.downcase(repository),
        uniq: true do
      {name, file}
    end
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.sort()
    |> Enum.map(fn {name, file} -> %{"repository" => name, "why" => "Named in #{file}"} end)
  end

  # Clones of the owner, then repositories that are only on GitHub and have tickets.
  defp candidates(clones, found, owners) do
    owners = Enum.map(owners, &String.downcase/1)
    own? = &(&1["meta"] == true or hd(String.split(key(&1), "/")) in owners)

    local =
      clones
      |> Enum.filter(own?)
      |> Enum.sort_by(&{Path.basename(&1["path"]) != short(&1), String.length(&1["path"])})

    # A fork can have the name of a clone, and then the clone has the Linear project.
    names = Enum.map(local, &plain(short(&1)))

    remote =
      for item <- found.github,
          !item["archived"],
          item = Map.put(item, "path", nil),
          (item["issues"] || 0) > 0 or
            (plain(short(item)) not in names and projects(item, found.projects) != []),
          do: item

    Enum.uniq_by(local ++ remote, &key/1)
  end

  defp projects(repository, projects) do
    name = Regex.escape(repository["repository"])
    written = repository["linear"] && repository["linear"] |> String.split(" / ") |> List.last()

    for project <- projects,
        project["id"] == repository["linear_id"] or
          (repository["linear_id"] == nil and written != nil and
             plain(project["name"]) == plain(written)) or
          plain(project["name"]) == plain(short(repository)) or
          (project["description"] || "") =~ ~r{(?<![\w/-])#{name}(?![\w-])}i do
      Map.take(project, ~w(id name))
    end
  end

  defp submodules(repositories) do
    by_path = Map.new(repositories, &{&1["path"], &1})

    for %{"submodule" => true, "repository" => name} = item when name != nil <- repositories,
        parent = by_path[item["parent"]],
        parent["repository"],
        reduce: %{} do
      all -> Map.update(all, key(parent), [name], &Enum.uniq(&1 ++ [name]))
    end
  end

  defp key(item), do: String.downcase(item["repository"])
  defp short(item), do: item["repository"] |> String.split("/") |> List.last()
  defp plain(name), do: name |> String.downcase() |> String.replace(~r/[^\p{L}\d]/u, "")
end
