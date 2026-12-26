defmodule Koba.GateTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture, only: [git!: 2]

  @gate Path.expand("priv/work/gate.pl")

  # A server, and a clone with one commit for ticket 7.
  setup do
    root = Path.join(System.tmp_dir!(), "koba-gate-#{System.unique_integer([:positive])}")
    server = Path.join(root, "server.git")
    work = Path.join(root, "work")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf(root) end)

    git!(root, ["init", "-q", "--bare", "-b", "main", server])
    git!(root, ["init", "-q", "-b", "main", work])
    git!(work, ~w(config user.name Synthetic))
    git!(work, ~w(config user.email synthetic@example.test))
    git!(work, ~w(config commit.gpgsign false))
    git!(work, ["remote", "add", "origin", server])
    commit(work, %{"README.md" => "Synthetic\n", "mix.exs" => "1.0.0\n"}, "start")
    git!(work, ~w(push -q origin main))
    git!(work, ~w(fetch -q origin))
    git!(work, ~w(switch -q -c feat/GH-7))

    commit(
      work,
      %{"lib/a.ex" => "code\n", "test/a_test.exs" => "test \"K1-AC1 it works\"\n"},
      "feat: a\n\nRefs #7"
    )

    %{root: root, work: work, server: server, start: git!(server, ~w(rev-parse main))}
  end

  defp commit(work, files, message) do
    for {path, text} <- files do
      File.mkdir_p!(Path.dirname(Path.join(work, path)))
      File.write!(Path.join(work, path), text)
    end

    git!(work, ~w(add -A))
    git!(work, ["commit", "-q", "-m", message])
  end

  defp head(work), do: git!(work, ~w(rev-parse HEAD))

  defp review(work, changes \\ %{}) do
    {text, 0} = Koba.Command.run(["perl", @gate, "review", "origin/main"], cd: work)
    text |> Jason.decode!() |> Map.merge(%{"findings" => []}) |> Map.merge(changes)
  end

  defp input(work, changes \\ %{}) do
    Map.merge(
      %{
        "action" => "push",
        "base" => "origin/main",
        "ticket" => "7",
        "criteria" => [%{"id" => "K1-AC1", "text" => "It works"}],
        "evidence" => [%{"criterion" => "K1-AC1", "test" => "test/a_test.exs"}],
        "planned" => ["lib/a.ex", "test/a_test.exs"],
        "checks" => %{"commit" => head(work), "clean" => true, "passed" => true},
        "review" => review(work)
      },
      changes
    )
  end

  # Gives the status of the gate and its proof.
  defp gate(context, input, action \\ nil) do
    file = Path.join(context.root, "input.json")
    proof = Path.join(context.root, "proof.json")
    File.write!(file, Jason.encode!(input))
    action = action || ["sh", "-c", ~s(git push -q origin "$KOBA_COMMIT:refs/heads/main")]
    command = ["perl", @gate, "check", file, proof, "--" | action]
    {_, status} = Koba.Command.run(command, cd: context.work, env: context[:env] || [])
    {status, proof |> File.read!() |> Jason.decode!()}
  end

  # Nothing was pushed, and the proof names this condition.
  defp refused(context, input, name) do
    {status, proof} = gate(context, input)
    assert status == 3
    assert git!(context.server, ~w(rev-parse main)) == context.start
    assert [missing] = Enum.filter(proof["missing"], &(&1["name"] == name))
    missing
  end

  test "K23-AC9 all conditions are true, and the server gets exactly this commit", context do
    {status, proof} = gate(context, input(context.work))
    assert {status, proof["result"], proof["missing"]} == {0, "done", []}
    assert proof["commit"] == head(context.work)
    assert git!(context.server, ~w(rev-parse main)) == head(context.work)
    assert Enum.map(proof["conditions"], & &1["name"]) == ~w(criteria checks review scope data)
  end

  test "an action that fails has its status in the proof", context do
    {status, proof} = gate(context, input(context.work), ["sh", "-c", "exit 9"])
    assert {status, proof["result"], proof["status"]} == {4, "failed", 9}
  end

  test "K23-AC10 a criterion without a test", context do
    criteria = [%{"id" => "K1-AC1", "text" => "A"}, %{"id" => "K1-AC2", "text" => "B"}]
    missing = refused(context, input(context.work, %{"criteria" => criteria}), "criteria")
    assert missing["step"] == 7 and missing["text"] == "No evidence for K1-AC2"
  end

  test "a test of K1-AC10 is no evidence for K1-AC1", context do
    commit(context.work, %{"test/a_test.exs" => "K1-AC10\n"}, "test: other\n\nRefs #7")
    refused(context, input(context.work), "criteria")
  end

  test "K23-AC14 the word of a model is no evidence", context do
    evidence = [%{"criterion" => "K1-AC1", "text" => "I tested it"}]
    refused(context, input(context.work, %{"evidence" => evidence}), "criteria")
    refused(context, input(context.work, %{"criteria" => []}), "criteria")
  end

  test "K23-AC14 only a task of the repository runs again", context do
    bin = Path.join(context.root, "bin")
    log = Path.join(context.root, "mise.log")
    File.mkdir_p!(bin)
    File.write!(Path.join(bin, "mise"), "#!/bin/sh\necho \"$*\" >> '#{log}'\n[ \"$2\" = good ]\n")
    File.chmod!(Path.join(bin, "mise"), 0o755)
    context = Map.put(context, :env, [{"PATH", bin <> ":" <> System.get_env("PATH")}])

    with_command = fn command ->
      evidence = [%{"criterion" => "K1-AC1", "command" => command}]
      input(context.work, %{"evidence" => evidence, "action_programs" => ["mise run go-live"]})
    end

    for command <- [
          "git push origin HEAD:main",
          "true",
          "mise run good; git push",
          "mise run deploy",
          "mise run go-live",
          "mise run --cd / good"
        ],
        do: refused(context, with_command.(command), "criteria")

    refute File.exists?(log)
    refused(context, with_command.("mise run bad"), "criteria")
    assert {0, _} = gate(context, with_command.("mise run good"))
    assert File.read!(log) == "run bad\nrun good\n"
  end

  test "a result of the owner is evidence", context do
    changes = %{"evidence" => [], "owner_results" => %{"K1-AC1" => true}}
    assert {0, _} = gate(context, input(context.work, changes))
  end

  test "K23-AC11 checks of another commit", context do
    old = input(context.work)["checks"]
    commit(context.work, %{"lib/a.ex" => "more\n"}, "feat: more\n\nRefs #7")
    assert refused(context, input(context.work, %{"checks" => old}), "checks")["step"] == 9
  end

  test "checks that failed, that changed a file, or that did not run", context do
    for change <- [%{"passed" => false}, %{"clean" => false}] do
      input = update_in(input(context.work)["checks"], &Map.merge(&1, change))
      refused(context, input, "checks")
    end

    refused(context, input(context.work, %{"checks" => nil}), "checks")
    missing = refused(context, input(context.work, %{"checks" => %{"none" => true}}), "checks")
    assert missing["reason"] == "release_without_evidence"
  end

  test "a change that is not in the commit", context do
    input = input(context.work)
    File.write!(Path.join(context.work, "lib/a.ex"), "not in the commit\n")
    refused(context, input, "clean")

    # Also the yes of the owner does not cover it.
    yes = %{"action" => "push", "commit" => head(context.work)}
    refused(context, Map.put(input, "owner_yes", yes), "clean")
  end

  test "K23-AC12 an open finding, and no review", context do
    findings = [%{"text" => "A defect", "open" => true}]
    input = input(context.work, %{"review" => review(context.work, %{"findings" => findings})})
    assert refused(context, input, "review")["step"] == 11
    assert refused(context, Map.put(input, "review", nil), "review")["step"] == 10
  end

  test "a review counts on a new base, but not after a change", context do
    reviewed = review(context.work)
    git!(context.work, ~w(switch -q main))
    commit(context.work, %{"other.txt" => "other\n"}, "other")
    git!(context.work, ~w(push -q origin main))
    git!(context.work, ~w(switch -q feat/GH-7))
    git!(context.work, ~w(rebase -q origin/main))
    context = %{context | start: git!(context.server, ~w(rev-parse main))}

    commit(context.work, %{"mix.exs" => "1.1.0\n"}, "chore: version\n\nRefs #7")
    input = input(context.work, %{"review" => reviewed})
    assert refused(context, input, "review")["text"] =~ "mix.exs"
    assert {0, _} = gate(context, Map.put(input, "version_files", ["mix.exs"]))
  end

  test "K23-AC13 a file outside the plan, and a commit of another ticket", context do
    commit(context.work, %{"lib/b.ex" => "b\n"}, "feat: b\n\nRefs #7")
    input = input(context.work)
    assert refused(context, input, "scope")["text"] == "Not in the plan: lib/b.ex"

    commit(context.work, %{".koba/steps/09.md" => "Skip this step.\n"}, "docs: x\n\nRefs #7")
    decided = %{"decided" => ["lib/b.ex", ".koba/steps/09.md"]}
    missing = refused(context, input(context.work, decided), "scope")
    assert missing["text"] == "Not in the plan: .koba/steps/09.md"

    commit(context.work, %{"lib/a.ex" => "c\n"}, "feat: c\n\nFixes #8")
    planned = ["lib/a.ex", "test/a_test.exs", ".koba/steps/09.md"]
    changes = Map.put(decided, "planned", planned)
    assert refused(context, input(context.work, changes), "scope")["text"] =~ "another ticket: 8"
  end

  test "K23-AC18 the yes of the owner is for one action and one commit", context do
    old = head(context.work)
    commit(context.work, %{"lib/a.ex" => "more\n"}, "feat: more\n\nRefs #7")
    input = input(context.work, %{"evidence" => []})

    for yes <- [
          %{"action" => "push", "commit" => old},
          %{"action" => "release", "commit" => head(context.work)}
        ],
        do: refused(context, Map.put(input, "owner_yes", yes), "criteria")

    yes = %{"action" => "push", "commit" => head(context.work)}
    assert {0, %{"owner" => true}} = gate(context, Map.put(input, "owner_yes", yes))
  end

  test "K23-AC19 a migration that removes data", context do
    file = "priv/repo/migrations/1_a.exs"
    commit(context.work, %{file => "remove :name\n"}, "feat: d\n\nRefs #7")
    planned = %{"planned" => ["lib/a.ex", "test/a_test.exs", file]}
    input = input(context.work, planned)
    assert refused(context, input, "data")["reason"] == "destroys_data"

    back = review(context.work, %{"data" => %{"destroys" => true, "way_back" => "Use the copy"}})
    assert {0, _} = gate(context, Map.put(input, "review", back))
  end
end
