defmodule Koba.ConfigTest do
  use ExUnit.Case, async: true

  alias Koba.Config

  @moduletag :tmp_dir

  defp write(root, text) do
    path = Path.join(root, "koba.json")
    File.write!(path, text)
    path
  end

  test "no file gives the empty configuration", %{tmp_dir: root} do
    assert {:ok, config} = Config.load(Path.join(root, "koba.json"))
    assert config == Config.empty()
  end

  test "reads the file and fills each missing value", %{tmp_dir: root} do
    path =
      write(root, ~s({"schema_version": 1, "repositories": [{"repository": "Example/App"}]}))

    assert {:ok, config} = Config.load(path)

    assert %{"github_issues" => true, "linear_projects" => []} =
             Config.find(config, "example/app")

    assert Config.find(config, "example/other") == nil
    assert Config.github_issues?(config, "example/other")
  end

  test "K7-AC4 names what is wrong", %{tmp_dir: root} do
    assert {:error, "koba.json is not valid JSON" <> _} = Config.load(write(root, "{"))

    assert {:error, "schema_version must be 1"} = Config.load(write(root, "{}"))

    for {repositories, message} <- [
          {~s([{"path": "x"}]), ~s(repositories: item 1 needs "repository", as "owner/name")},
          {~s([{"repository": "a/b"}, {"repository": "A/B"}]),
           "repositories: A/B is there twice"},
          {~s([{"repository": "a/b", "linear_projects": ["App"]}]),
           ~s(a/b: each item of linear_projects needs "id" and "name")},
          {~s([{"repository": "a/b", "related": [{"why": "x"}]}]),
           ~s(a/b: each item of related needs "repository")},
          {~s([{"repository": "a/b", "relatd": []}]), ~s(a/b: unknown field "relatd")}
        ] do
      path = write(root, ~s({"schema_version": 1, "repositories": #{repositories}}))
      assert Config.load(path) == {:error, message}
    end
  end

  test "K11 the flow must name its branches", %{tmp_dir: root} do
    load = fn flow ->
      Config.load(write(root, ~s({"schema_version": 1, "flow": #{flow}, "repositories": []})))
    end

    assert {:ok, %{"flow" => %{"branches" => ["dev", "main"]}}} =
             load.(~s({"branches": ["dev", "main"], "production_tag": "v*"}))

    for {flow, message} <- [
          {~s({"branches": []}), "flow: branches must name one or more branches"},
          {~s({"production_tag": "v*"}), "flow: branches must name one or more branches"},
          {~s({"branches": ["dev", "release/*"]}),
           "flow: the last branch must be one branch, without *"},
          {~s({"branches": ["main"], "production_tag": 1}), "flow: production_tag must be text"},
          {~s({"branches": ["main"], "tag": "v*"}), ~s(flow: unknown field "tag")}
        ] do
      assert load.(flow) == {:error, message}
    end

    entry = ~s({"repository": "a/b", "flow": {"branches": []}})
    path = write(root, ~s({"schema_version": 1, "repositories": [#{entry}]}))
    assert {:error, "a/b: flow: branches must" <> _} = Config.load(path)

    # The setup does not write a flow that nobody chose.
    refute Config.encode(%{Config.empty() | "repositories" => [%{"repository" => "a/b"}]}) =~
             "flow"
  end

  test "a status must have a meaning that Koba knows", %{tmp_dir: root} do
    path = write(root, ~s({"schema_version": 1, "linear": {"statuses": {"Soon": "Perhaps"}}}))

    assert {:error, ~s(linear.statuses: "Perhaps" is not a status that Koba knows)} =
             Config.load(path)
  end

  test "K22-AC3 checks the corrections of a repository, and writes only the ones that exist" do
    file = fn more ->
      entry = Map.merge(%{"repository" => "example/app"}, more)
      Config.normalize(%{"schema_version" => 1, "repositories" => [entry]})
    end

    {:ok, config} = file.(%{})
    assert Config.branch_names(config, "example/app") == "{type}/{ticket}-{title}"
    assert Config.worktrees(config, "example/app") == ".worktrees"
    for field <- ~w(default_branch worktrees sources), do: refute(Config.encode(config) =~ field)

    own = %{
      "default_branch" => "dev",
      "branch_names" => "work/{ticket}",
      "worktrees" => "../app-worktrees",
      "statuses" => %{"Ready" => "Manual testing"},
      "sources" => ["docs/delivery.toml"]
    }

    {:ok, config} = file.(own)
    assert config |> Config.encode() |> Jason.decode!() |> Config.normalize() == {:ok, config}
    assert Config.default_branch(config, "Example/App") == "dev"
    assert Config.statuses(config, "example/app") == own["statuses"]

    for {field, values} <- %{
          "default_branch" => ["", "-x", "a b", "a..b", "a.lock", "a\n", "/a", 7],
          "branch_names" => ["{type}/{title}", "{ticket} x", "{other}/{ticket}", "x{ticket}", 7],
          "worktrees" => [
            "/tmp/x",
            "..",
            "../..",
            "../../x",
            "a/../b",
            ".",
            "-x",
            ".git/x",
            "a b"
          ],
          "statuses" => [%{"Ready" => "Unknown"}, []],
          "sources" => ["a.toml", ["../a.toml"], ["/etc/a.toml"], [""]]
        },
        value <- values do
      assert {:error, "example/app: " <> _} = file.(%{field => value}), inspect({field, value})
    end
  end

  test "writes stable text that a person can edit", %{tmp_dir: root} do
    entries = for n <- 1..40, do: %{"repository" => "example/r#{n}", "path" => "r#{n}"}
    text = Config.encode(%{Config.empty() | "repositories" => entries})
    path = write(root, text)
    {:ok, config} = Config.load(path)
    assert Config.encode(config) == Config.encode(%{config | "repositories" => entries})
    assert text =~ ~r/"schema_version".*"github_owners".*"linear".*"repositories"/s
    assert text =~ ~r/"repository": "example\/r1",\n\s+"path": "r1",\n\s+"github_issues": true/
  end
end
