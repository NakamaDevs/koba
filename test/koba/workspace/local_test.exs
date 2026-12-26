defmodule Koba.Workspace.LocalTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture

  alias Koba.Workspace.Local

  @moduletag :tmp_dir

  defp named(app, teams \\ []), do: Local.named(app, Local.stages(app), teams)

  @flow [
    %{"name" => "integration/*", "kind" => "shared"},
    %{"name" => "dev", "kind" => "branch"},
    %{"name" => "main", "kind" => "main"},
    %{"name" => "prod-*", "kind" => "production"}
  ]

  # A pull request with two commits goes to an integration branch, and that goes
  # to dev as one new commit.
  defp squashed!(root) do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    git!(app, ["update-ref", "refs/remotes/origin/main", "main"])
    git!(app, ["checkout", "-q", "-b", "feat/GH-7-x"])
    commit!(app, "one")
    commit!(app, "two")
    head = git!(app, ["rev-parse", "HEAD"])
    git!(app, ["checkout", "-q", "-b", "server-dev", "main"])
    git!(app, ["merge", "-q", "--squash", "feat/GH-7-x"])
    git!(app, ["commit", "-q", "-m", "feat: x\n\nRefs #7"])
    git!(app, ["update-ref", "refs/remotes/origin/dev", "HEAD"])
    squash = git!(app, ["rev-parse", "HEAD"])
    git!(app, ["checkout", "-q", "main"])
    git!(app, ["branch", "-q", "-D", "server-dev"])
    %{app: app, head: head, squash: squash}
  end

  test "K11 a stage that the clone does not have is not in the flow", %{tmp_dir: root} do
    %{app: app} = squashed!(root)
    assert Enum.map(Local.stages(app, @flow), & &1["name"]) == ["dev", "main"]
    git!(app, ["tag", "prod-1", "main"])
    git!(app, ["update-ref", "refs/remotes/origin/integration/app-1", "main"])
    assert Local.stages(app, @flow) == @flow
  end

  test "K26-AC18 gives the tickets that one message names" do
    message = "feat: x (APP-3)\n\nRefs #7, and Fixes app-9. See APP-4 and #8."
    assert Local.tickets(message, ["APP"]) == ["7", "APP-3", "APP-9"]
    assert Local.tickets(message, []) == ["7"]
    assert Local.tickets("", ["APP"]) == []
  end

  test "K11-AC2 gives the farthest stage of a ticket and of a merge commit", %{tmp_dir: root} do
    %{app: app, squash: squash, head: head} = squashed!(root)
    at = fn -> Local.stages(app, @flow) end

    merged = fn shas ->
      pulls =
        for {sha, n} <- Enum.with_index(shas), do: merged_pull(n, "x#{n}", "other", sha, "none")

      Local.facts(app, at.(), pulls)["merged"]
    end

    assert Local.named(app, at.(), []) == %{"7" => "dev"}
    assert merged.([squash, head, "unknown", nil]) == %{squash => "dev"}

    git!(app, ["update-ref", "refs/remotes/origin/main", squash])
    git!(app, ["tag", "prod-1", squash])
    assert Local.named(app, at.(), []) == %{"7" => "prod-*"}
    assert merged.([squash]) == %{squash => "prod-*"}
  end

  defp merged_pull(number, branch, base, commit, head, at \\ DateTime.utc_now()) do
    %{
      "number" => number,
      "branch" => branch,
      "base" => base,
      "merge_commit" => commit,
      "head" => head,
      "fork" => false,
      "merged_at" => DateTime.to_iso8601(at)
    }
  end

  test "K11-AC8 finds work that a force-update removed", %{tmp_dir: root} do
    %{app: app, squash: squash, head: head} = squashed!(root)
    stages = Local.stages(app, @flow)
    main = git!(app, ["rev-parse", "main"])
    before = DateTime.add(DateTime.utc_now(), -1, :hour)
    later = DateTime.add(DateTime.utc_now(), 1, :hour)

    first = merged_pull(1, "feat/GH-7-x", "dev", squash, head, before)
    # Dev had the work when it went to an integration branch.
    good = merged_pull(2, "dev", "integration/a", "m2", squash, before)
    assert %{"gone" => [], "lost" => [], "unread" => []} = Local.facts(app, stages, [first, good])

    git!(app, ["update-ref", "--create-reflog", "refs/remotes/origin/dev", main])
    bad = merged_pull(3, "dev", "integration/b", "m3", main, before)
    unread = merged_pull(4, "dev", "integration/c", "m4", String.duplicate("a", 40), before)
    facts = Local.facts(app, stages, [first, good, bad, unread])
    assert facts["gone"] == [1]
    # The three pull requests from dev are also from the same source branch.
    assert "1>3" in facts["lost"] and "1>2" not in facts["lost"]
    assert facts["unread"] == [4]

    # The merge is newer than the clone, so the clone cannot say that it is gone.
    assert Local.facts(app, stages, [%{first | "merged_at" => DateTime.to_iso8601(later)}])[
             "gone"
           ] == []
  end

  test "K11 a merged pull request has the local commits", %{tmp_dir: root} do
    %{app: app, head: head} = squashed!(root)
    stages = Local.stages(app, @flow)
    pull = %{"branch" => "feat/GH-7-x", "head" => head}
    assert %{"7" => [%{"commits" => 2}]} = Local.ticket_work(app, [], stages, [])
    assert Local.ticket_work(app, [], stages, [pull]) == %{}

    # Only the commit after the pull request is still local work.
    git!(app, ["checkout", "-q", "feat/GH-7-x"])
    commit!(app, "three")
    git!(app, ["checkout", "-q", "main"])
    assert %{"7" => [%{"commits" => 1}]} = Local.ticket_work(app, [], stages, [pull])
    # Another branch, and a commit that this clone does not have.
    others = [%{pull | "branch" => "other"}, %{pull | "head" => String.duplicate("a", 40)}]
    assert %{"7" => [%{"commits" => 3}]} = Local.ticket_work(app, [], stages, others)
  end

  test "K3-AC1 finds the parent, a child, and a submodule, but no worktree", %{tmp_dir: root} do
    repository!(root, "git@github.com:Example/workspace.git")
    library = repository!(Path.join(root, "library"), "https://github.com/Example/library.git")
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    git!(app, ["submodule", "add", "-q", library, "vendored/library"])
    git!(app, ["worktree", "add", "-q", "-b", "feat/GH-1-x", Path.join(root, "app-worktree")])
    repository!(Path.join(root, "app/tmp/test"), "git@github.com:Other/test.git")
    repository!(Path.join(root, "app/node_modules/package"), "git@github.com:Other/package.git")

    File.write!(
      Path.join(root, ".meta"),
      ~s({"projects": {"app": "git@github.com:Example/app.git"}})
    )

    found = Map.new(Local.scan(root), &{&1["path"], &1})
    # K8-AC3
    refute "library" in Enum.map(Local.scan(root, ["library"]), & &1["path"])

    assert Map.keys(found) |> Enum.sort() == [".", "app", "app/vendored/library", "library"]
    assert found["."]["parent"] == nil
    assert found["app"]["parent"] == "."
    assert found["app/vendored/library"]["parent"] == "app"
    assert found["app/vendored/library"]["submodule"]
    assert found["app"]["repository"] == "Example/app"
    assert found["library"]["repository"] == "Example/library"
    assert found["app"]["worktrees"] == 1
    assert found["app"]["meta"]
    refute found["library"]["meta"]
    assert found["app"]["commits"] |> Map.values() |> Enum.sum() == 1
  end

  test "K4-AC2 gives the tickets that a commit in main names", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    commit!(app, "fix: something\n\nRefs #12")
    commit!(app, "feat: something\n\nFixes #7")
    commit!(app, "docs: compare with #99")
    git!(app, ["update-ref", "refs/remotes/origin/main", "main"])
    assert named(app) == %{"7" => "main", "12" => "main"}
  end

  test "K3-AC5 gives the commits and changed files of a ticket", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    git!(app, ["update-ref", "refs/remotes/origin/main", "main"])
    worktree = Path.join(app, ".worktrees/GH-9-old-name")
    git!(app, ["worktree", "add", "-q", "-b", "feat/GH-7-example", worktree])
    commit!(worktree, "second")
    File.write!(Path.join(worktree, "new.txt"), "x")
    git!(app, ["branch", "fix/GH-8-merged", "main"])
    git!(app, ["branch", "backup/GH-10-no-worktree", "feat/GH-7-example"])

    work = Local.ticket_work(app)

    # The branch name is stronger than the folder name.
    assert work["7"] == [
             %{
               "branch" => "feat/GH-7-example",
               "folder" => ".worktrees/GH-9-old-name",
               "commits" => 1,
               "changes" => 1
             }
           ]

    refute Map.has_key?(work, "9")
    # A branch with no worktree and no new commit is not local work.
    refute Map.has_key?(work, "8")
    assert [%{"folder" => nil, "commits" => 1, "changes" => 0}] = work["10"]
  end

  test "K7-AC2 matches the number of a Linear issue", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    commit!(app, "fix: something (APP-3)")
    commit!(app, "fix: something\n\nFixes app-4\nBlocked by APP-5 and UTF-8")
    git!(app, ["update-ref", "refs/remotes/origin/main", "main"])

    git!(app, ["worktree", "add", "-q", "-b", "feature/app-7-example", Path.join(root, "app-eng")])

    commit!(Path.join(root, "app-eng"), "second")
    git!(app, ["branch", "fix/utf-8-text", "feature/app-7-example"])

    work = Local.ticket_work(app, ["APP"])
    assert Map.keys(work) == ["APP-7"]
    assert [%{"branch" => "feature/app-7-example", "commits" => 1}] = work["APP-7"]
    assert named(app, ["APP"]) == %{"APP-3" => "main", "APP-4" => "main"}
  end

  test "K6-AC5 finds the Linear project of a repository", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    repository!(Path.join(root, "plain"), "git@github.com:Example/plain.git")
    File.mkdir_p!(Path.join(app, ".nakama"))

    File.write!(Path.join(app, ".nakama/repository.toml"), """
    [[skills.sources]]
    name = "other"

    [linear]
    team = "ABC"
    project = "My App"
    """)

    assert [%{"linear" => "ABC / My App"}, %{"linear" => nil}] = Local.scan(root)
  end

  test "K6 compares with the default branch of the clone", %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    assert Local.base(app) == "origin/main"
    git!(app, ["update-ref", "refs/remotes/origin/trunk", "main"])
    git!(app, ["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/trunk"])
    assert Local.base(app) == "origin/trunk"
  end
end
