defmodule Koba.ProgramGitTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture, only: [git!: 2]
  import Koba.ProgramFixture

  setup :context

  describe "step 6" do
    test "puts the branch on the newest base, and keeps the open changes", context do
      commit(context.work, "b.txt", "mine\n")
      write(context.work, "a.txt", "start\nopen\n")
      write(context.work, "docs/spec.md", "spec\n")
      new = other_change(context, "c.txt", "other\n")

      result = run(context, "koba:base", %{step: 6})
      assert result["status"] == 0
      assert git!(context.work, ~w(rev-parse HEAD^)) == new
      assert File.read!(Path.join(context.work, "a.txt")) == "start\nopen\n"
      assert File.exists?(Path.join(context.work, "docs/spec.md"))

      # A second start has nothing to do.
      head = head(context)
      assert run(context, "koba:base", %{step: 6})["status"] == 0
      assert head(context) == head
    end

    test "a branch on the server gets a merge, so that no force push is necessary", context do
      commit(context.work, "b.txt", "mine\n")
      mine = head(context)
      git!(context.work, ~w(push -q origin feat/GH-7-search))
      new = other_change(context, "c.txt", "other\n")

      assert run(context, "koba:base", %{step: 6})["status"] == 0
      assert git!(context.work, ~w(rev-parse HEAD^1 HEAD^2)) == "#{mine}\n#{new}"
      git!(context.work, ~w(push -q origin feat/GH-7-search))
    end

    test "a conflict changes nothing", context do
      commit(context.work, "a.txt", "mine\n")
      head = head(context)
      other_change(context, "a.txt", "other\n")

      result = run(context, "koba:base", %{step: 6})
      assert result["status"] == 1
      assert summary(result) =~ "Conflicts: a.txt"
      assert head(context) == head
      assert git!(context.work, ~w(status --porcelain)) == ""
      assert git!(context.work, ~w(symbolic-ref --short HEAD)) == "feat/GH-7-search"
    end

    test "open changes that do not fit are a failure", context do
      write(context.work, "a.txt", "open\n")
      other_change(context, "a.txt", "other\n")
      result = run(context, "koba:base", %{step: 6})
      assert result["status"] == 1
      assert summary(result) =~ "git stash"
    end

    test "refuses another branch, and a server that does not answer", context do
      assert summary(run(context, "koba:base", %{step: 6, branch: "feat/other"})) =~
               "not on feat/other"

      File.rename!(context.server, context.server <> ".gone")
      assert summary(run(context, "koba:base", %{step: 6})) =~ "could not fetch"
    end
  end

  describe "step 8" do
    @parts %{
      "3" => %{files: ["docs/spec ñ.md"]},
      "5" => "missing",
      "7" => %{files: ["b.txt", "a.txt"], summary: "Search finds v1.2 links. It also has a test."}
    }

    test "commits the files that the handoffs name", context do
      write(context.work, "docs/spec ñ.md", "spec\n")
      write(context.work, "b.txt", "new\n")
      File.rm!(Path.join(context.work, "a.txt"))

      result = run(context, "koba:commit", %{step: 8, parts: @parts})
      assert result["status"] == 0
      assert result["commit"] == head(context)
      assert Enum.sort(result["handoff"]["files"]) == ["a.txt", "b.txt", "docs/spec ñ.md"]
      assert git!(context.work, ~w(status --porcelain)) == ""

      assert git!(context.work, ~w(log -1 --format=%B)) ==
               "feat: search finds v1.2 links\n\nSearch finds v1.2 links. It also has a test.\n\nRefs #7"

      # A second start makes no second commit.
      assert run(context, "koba:commit", %{step: 8, parts: @parts})["commit"] == result["commit"]
    end

    test "gives a file that no handoff names to Claude", context do
      write(context.work, "b.txt", "new\n")
      write(context.work, "notes.txt", "?\n")
      head = head(context)
      result = run(context, "koba:commit", %{step: 8, parts: @parts})
      assert result["status"] == 20
      assert summary(result) =~ "notes.txt"
      refute summary(result) =~ "b.txt"
      assert head(context) == head
    end

    test "says that nothing changed", context do
      result = run(context, "koba:commit", %{step: 8})
      assert %{"status" => 0, "handoff" => %{"result" => "nothing_to_do"}} = result
    end

    test "a hook of the repository can refuse the commit", context do
      git!(context.work, ["config", "core.hooksPath", Path.join(context.root, "hooks")])

      program(
        tap(Path.join(context.root, "hooks"), &File.mkdir_p!/1),
        "pre-commit",
        "echo Bad; exit 1"
      )

      write(context.work, "b.txt", "new\n")
      result = run(context, "koba:commit", %{step: 8, parts: @parts})
      assert result["status"] == 1
      assert summary(result) =~ "Bad"
    end
  end
end
