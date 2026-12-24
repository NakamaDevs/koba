defmodule Koba.SetupTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture

  alias Koba.{Config, Setup}

  defp local(name, more \\ %{}) do
    Map.merge(
      %{
        "path" => name,
        "parent" => ".",
        "repository" => "Example/#{name}",
        "submodule" => false,
        "linear" => nil
      },
      more
    )
  end

  defp github(name, issues),
    do: %{"repository" => "Example/#{name}", "issues" => issues, "archived" => false}

  defp project(id, name, description \\ ""),
    do: %{"id" => id, "name" => name, "description" => description}

  defp find(result, name), do: Config.find(result.config, "Example/" <> name)

  test "finds the trackers of each repository" do
    result =
      Setup.merge(Config.empty(), %{
        repositories: [
          local("app", %{"linear" => "APP / Mobile App"}),
          local("bank"),
          local("site"),
          local("moved", %{"linear_id" => "p4", "linear" => "APP"}),
          local("mystery"),
          local("lib", %{"parent" => "app", "submodule" => true, "repository" => "Other/lib"})
        ],
        github: [
          github("site", 4),
          github("bank", 2),
          github("app", 0),
          %{github("x", 0) | "repository" => "Fork/bank"}
        ],
        projects: [
          project("p1", "Mobile App"),
          project("p2", "Money", "Repository Example/bank."),
          project("p3", "Bank"),
          project("p4", "New Name"),
          project("p5", "Alone")
        ],
        teams: ["APP"],
        workspace: "example",
        owners: ["Example"],
        related: %{}
      })

    assert %{"github_issues" => false, "submodules" => ["Other/lib"]} = app = find(result, "app")
    assert app["linear_projects"] == [%{"id" => "p1", "name" => "Mobile App"}]

    # A project that names the repository, and one with the same name.
    assert %{"github_issues" => true} = bank = find(result, "bank")
    assert Enum.map(bank["linear_projects"], & &1["id"]) == ["p2", "p3"]

    assert Config.find(result.config, "Fork/bank") == nil
    assert %{"github_issues" => true, "linear_projects" => []} = find(result, "site")
    assert [%{"id" => "p4", "name" => "New Name"}] = find(result, "moved")["linear_projects"]
    assert result.no_tracker == ["Example/mystery"]
    assert Enum.map(result.no_repository, & &1["name"]) == ["Alone"]
    assert result.config["linear"]["teams"] == ["APP"]
  end

  test "K7-AC3 keeps each value that the owner wrote" do
    owner = %{
      "repository" => "Example/app",
      "github_issues" => true,
      "linear_projects" => [],
      "submodules" => ["Other/old"],
      "related" => [%{"repository" => "Example/server", "why" => "API"}]
    }

    {:ok, config} =
      Config.normalize(%{
        "schema_version" => 1,
        "github_owners" => ["Chosen", "Example"],
        "repositories" => [owner]
      })

    found = %{
      repositories: [local("app"), local("new")],
      github: [],
      projects: [project("p1", "App")],
      teams: ["APP"],
      workspace: "example",
      owners: ["Example"],
      related: %{"Example/app" => [%{"repository" => "Example/new", "why" => "mix.exs"}]}
    }

    result = Setup.merge(config, found)
    app = find(result, "app")
    assert app["github_issues"]
    assert app["linear_projects"] == []
    assert app["related"] == owner["related"]
    assert app["submodules"] == []
    assert result.config["github_owners"] == ["Chosen", "Example"]
    assert result.added == ["Example/new"]
    assert Setup.merge(result.config, found).config == result.config
  end

  @tag :tmp_dir
  test "finds relations in the package files", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")

    File.write!(Path.join(app, "pubspec.yaml"), """
    homepage: https://github.com/example/app
    dependencies:
      ui:
        git: https://github.com/Example/ui.git
      other: {git: https://github.com/Stranger/other.git}
    """)

    File.write!(Path.join(app, "README.md"), "https://github.com/Example/server")
    git!(app, ["add", "."])

    assert Setup.related(app, "Example/app", ["Example/app", "Example/ui", "Example/server"]) ==
             [%{"repository" => "Example/ui", "why" => "Named in pubspec.yaml"}]
  end
end
