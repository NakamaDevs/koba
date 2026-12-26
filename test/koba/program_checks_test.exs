defmodule Koba.ProgramChecksTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture, only: [git!: 2]
  import Koba.ProgramFixture

  setup :context

  describe "step 9" do
    test "runs each check, also after a failure", context do
      checks = ["checks:format", "checks:test"]
      result = run(context, "koba:checks", %{checks: checks})
      assert result["status"] == 0

      assert Enum.map(result["handoff"]["evidence"], & &1["command"]) ==
               Enum.map(checks, &"mise run #{&1}")

      write(context.root, "checks:format.fails", "")
      result = run(context, "koba:checks", %{checks: checks})
      assert result["status"] == 1
      assert summary(result) == "These checks failed: checks:format"

      assert context.root
             |> Path.join("mise.log")
             |> File.read!()
             |> String.split("\n", trim: true)
             |> length() == 4
    end

    test "stops when the setup failed", context do
      write(context.root, "checks:setup.fails", "")

      assert run(context, "koba:checks", %{checks: ["checks:setup", "checks:test"]})["status"] ==
               1

      refute File.read!(Path.join(context.root, "mise.log")) =~ "checks:test"
    end

    test "says that the repository has no checks", context do
      result = run(context, "koba:checks")
      assert result["status"] == 0
      refute result["handoff"]["evidence"]
      assert summary(result) =~ "no checks"
    end
  end

  describe "step 13" do
    test "waits until the server has the commit", context do
      commit(context.work, "b.txt", "mine\n")
      parts = %{"12" => %{commit: head(context)}}
      assert run(context, "koba:main", %{step: 13, parts: parts})["status"] == 10

      git!(context.work, ~w(push -q origin HEAD:main))
      git!(context.work, ~w(commit -q --allow-empty -m later))
      result = run(context, "koba:main", %{step: 13, parts: parts})
      assert result["status"] == 0
      assert result["commit"] == parts["12"].commit
    end
  end

  describe "step 14" do
    defp tests(context, checks \\ []) do
      input = %{step: 14, checks: checks, parts: %{"13" => %{commit: head(context)}}}
      run(context, "koba:tests", input)
    end

    test "waits for the tests of exactly this commit", context do
      write(context.root, "tests.1", "in_progress\t\tCI\n")
      write(context.root, "tests.2", "completed\tsuccess\tCI\ncompleted\tskipped\tDocs\n")
      result = tests(context)
      assert result["status"] == 0
      assert summary(result) == "These tests passed on the server: CI, Docs"

      assert File.read!(Path.join(context.root, "gh.log")) =~
               "commits/#{head(context)}/check-runs"
    end

    test "a failed test, a test without an end, and an error of GitHub are not good", context do
      write(context.root, "tests.1", "in_progress\t\tCI\n")
      assert tests(context)["status"] == 10
      write(context.root, "tests.1", "in_progress\t\tCI\ncompleted\tfailure\tLint\n")
      result = tests(context)
      assert result["status"] == 1
      assert summary(result) == "These tests failed on the server: Lint"
      write(context.root, "gh.fails", "")
      assert summary(tests(context, ["verify"])) =~ "HTTP 502"
      refute File.exists?(Path.join(context.root, "mise.log"))
    end

    test "without tests on the server, the checks run in a clean copy", context do
      commit(context.work, "mix.exs", "")
      write(context.work, "open.txt", "not in the commit\n")
      write(context.work, "a.txt", "not in the commit\n")

      program(
        context.bin,
        "mise",
        ~s(echo "$*"; pwd; ls; cat ../a.txt a.txt 2>/dev/null; exit 0\n)
      )

      result = tests(context, ["verify"])
      assert result["status"] == 0
      assert result["output"] =~ "exec -- mix deps.get"
      assert result["output"] =~ "attempt/copy"
      assert result["output"] =~ "start"
      refute result["output"] =~ "open.txt"
      refute File.exists?(Path.join(context.run, "attempt/copy"))
      assert [%{"command" => "mise run verify"}] = result["handoff"]["evidence"]
    end

    test "a check that fails in the copy is a failure", context do
      write(context.root, "verify.fails", "")
      assert summary(tests(context, ["verify"])) == "These checks failed in a clean copy: verify"
      assert summary(tests(context)) =~ "have no tests"
    end
  end
end
