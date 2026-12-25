defmodule Koba.Cleanup.DiskTest do
  use ExUnit.Case, async: true
  import Koba.GitFixture

  alias Koba.Cleanup.Disk

  @moduletag :tmp_dir

  test "K5-AC1 to K5-AC4 reads each worktree and branch", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    git!(app, ["update-ref", "refs/remotes/origin/main", "main"])

    add = fn name ->
      git!(app, ["worktree", "add", "-q", "-b", "feat/#{name}", ".worktrees/#{name}"])
    end

    Enum.each(~w(GH-1-clean GH-2-changed GH-3-broken GH-4-busy), add)
    git!(app, ["branch", "fix/GH-5-branch"])
    git!(app, ["branch", "experiment"])

    folder = &Path.join([app, ".worktrees", &1])
    File.mkdir_p!(Path.join(folder.("GH-1-clean"), "build"))
    File.write!(Path.join(folder.("GH-1-clean"), "build/output"), String.duplicate("x", 200_000))
    File.write!(Path.join(app, ".git/info/exclude"), "build/\n")
    commit!(folder.("GH-2-changed"), "more")
    File.write!(Path.join(folder.("GH-2-changed"), "new.txt"), "x")
    File.rm!(Path.join(folder.("GH-3-broken"), ".git"))

    items = Disk.items(app, [Path.join(folder.("GH-4-busy"), "lib")])
    by_branch = Map.new(items, &{&1["branch"], &1})

    assert Enum.sort(Map.keys(by_branch)) ==
             ~w(experiment feat/GH-1-clean feat/GH-2-changed feat/GH-3-broken feat/GH-4-busy fix/GH-5-branch)

    clean = by_branch["feat/GH-1-clean"]
    assert %{"number" => 1, "commits" => 0, "changes" => 0, "in_use" => false} = clean
    assert clean["folder"] == ".worktrees/GH-1-clean"
    assert clean["build_kb"] >= 190
    assert clean["kb"] >= clean["build_kb"]

    assert %{"commits" => 1, "changes" => 1} = by_branch["feat/GH-2-changed"]
    # Without its .git file, Git would answer for the parent repository.
    assert %{"changes" => nil} = by_branch["feat/GH-3-broken"]
    assert %{"in_use" => true} = by_branch["feat/GH-4-busy"]
    assert %{"number" => 5, "folder" => nil, "kb" => 0} = by_branch["fix/GH-5-branch"]
    assert %{"number" => nil} = by_branch["experiment"]
  end

  test "K5-AC4 an unknown list of programs gives an unknown use", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    git!(app, ["worktree", "add", "-q", "-b", "GH-1", ".worktrees/GH-1"])
    # There is no origin/main, so Git cannot compare.
    assert [%{"in_use" => nil, "commits" => nil}] = Disk.items(app, nil)
  end

  test "K11-AC5 and K11-AC6 a merged pull request or a fixed stage protects the commits", %{
    tmp_dir: root
  } do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    git!(app, ["update-ref", "refs/remotes/origin/main", "main"])
    git!(app, ["checkout", "-q", "-b", "feat/GH-7-x"])
    commit!(app, "one")
    commit!(app, "two")
    head = git!(app, ["rev-parse", "HEAD"])
    git!(app, ["checkout", "-q", "main"])
    # The integration branch has the commits, and it can go away.
    git!(app, ["update-ref", "refs/remotes/origin/integration/a", head])

    stages = [
      %{"name" => "integration/*", "kind" => "shared"},
      %{"name" => "dev", "kind" => "branch"},
      %{"name" => "main", "kind" => "main"}
    ]

    items = &Disk.items(app, [], [], &1, &2)
    assert [%{"commits" => 2, "bases" => ["main"]}] = items.(stages, [])
    pull = %{"branch" => "feat/GH-7-x", "head" => head}
    assert [%{"commits" => 0}] = items.(stages, [pull])

    git!(app, ["update-ref", "refs/remotes/origin/dev", head])
    git!(app, ["branch", "dev", head])
    # The local copy of a stage is not a leftover.
    assert [%{"commits" => 0, "bases" => ["dev", "main"]}] = items.(stages, [])
  end

  test "K7-AC2 reads the number of a Linear issue", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    git!(app, ["branch", "feature/app-7-x"])
    assert [%{"number" => "APP-7"}] = Disk.items(app, [], ["APP"])
    assert [%{"number" => nil}] = Disk.items(app, [], [])
  end

  test "K5-AC5 a Docker volume with a ticket number names its ticket" do
    assert Disk.volume_name("app-dev-gh-35-postgres") == "Docker volume of #35"
    assert Disk.volume_name("app-postgres-data") == "Docker volume"
  end
end
