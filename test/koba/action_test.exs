defmodule Koba.ActionTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture, only: [git!: 2]

  @action Path.expand("priv/work/action.sh")

  setup do
    root = Path.join(System.tmp_dir!(), "koba-action-#{System.unique_integer([:positive])}")
    server = Path.join(root, "server.git")
    work = Path.join(root, "work")
    bin = Path.join(root, "bin")
    File.mkdir_p!(bin)
    on_exit(fn -> File.rm_rf(root) end)

    git!(root, ["init", "-q", "--bare", "-b", "main", server])
    git!(root, ["init", "-q", "-b", "main", work])
    git!(work, ~w(config user.name Synthetic))
    git!(work, ~w(config user.email synthetic@example.test))
    git!(work, ~w(config commit.gpgsign false))
    git!(work, ["remote", "add", "origin", server])
    commit(work, "start")
    git!(work, ~w(push -q origin main))
    git!(work, ~w(switch -q -c feat/GH-7))
    commit(work, "feat")
    File.write!(Path.join(root, "text.md"), "Synthetic\n")

    # Each file in the folder `gh` is one answer. A merge changes the state.
    gh = Path.join(root, "gh")
    File.mkdir_p!(gh)

    for {name, text} <- [number: "", state: "OPEN", review: "", merge: "CLEAN"],
        do: put(gh, name, text)

    File.write!(Path.join(bin, "gh"), """
    #!/bin/sh
    printf '%s\\n' "$*" >> "#{root}/gh.log"
    cd "#{gh}"
    case "$*" in
      "pr list "*) cat number ;;
      "pr create "*) printf 5 > number ;;
      "pr view "*"--json state "*) cat state ;;
      "pr view "*reviewDecision*) cat review ;;
      "pr view "*mergeStateStatus*) cat merge ;;
      "pr view "*mergeCommit*) printf abc ;;
      "repo view "*) printf %s --squash ;;
      "pr merge "*) printf MERGED > state ;;
      "release view "*) [ -e release ] ;;
      "release create "*) [ -e stop ] && exit 1; touch release ;;
    esac
    """)

    File.chmod!(Path.join(bin, "gh"), 0o755)
    %{root: root, server: server, work: work, bin: bin, gh: gh}
  end

  defp put(folder, name, text), do: File.write!(Path.join(folder, to_string(name)), text)

  defp commit(work, text) do
    File.write!(Path.join(work, "a.txt"), text)
    git!(work, ~w(add -A))
    git!(work, ["commit", "-q", "-m", text])
  end

  defp head(work), do: git!(work, ~w(rev-parse HEAD))
  defp main(context), do: git!(context.server, ~w(rev-parse main))

  defp action(context, words) do
    env = [
      {"PATH", context.bin <> ":" <> System.get_env("PATH")},
      {"KOBA_COMMIT", head(context.work)}
    ]

    {output, status} = Koba.Command.run(["sh", @action | words], cd: context.work, env: env)
    {status, output}
  end

  defp json(output),
    do: output |> String.split("\n", trim: true) |> List.last() |> Jason.decode!()

  defp log(context) do
    case File.read(Path.join(context.root, "gh.log")) do
      {:ok, text} -> text
      _ -> ""
    end
  end

  # Another person pushes to main first.
  defp other_push(context) do
    other = Path.join(context.root, "other")
    git!(context.root, ["clone", "-q", context.server, other])
    git!(other, ~w(config user.name Synthetic))
    git!(other, ~w(config user.email synthetic@example.test))
    git!(other, ~w(config commit.gpgsign false))
    commit(other, "other")
    git!(other, ~w(push -q origin main))
  end

  test "K23-AC9 K23-AC25 a push to main, and a second start changes nothing", context do
    assert {0, output} = action(context, ~w(push-main main))
    assert json(output) == %{"commit" => head(context.work)}
    assert main(context) == head(context.work)

    assert {0, output} = action(context, ~w(push-main main))
    assert output =~ "already has this commit"
  end

  test "newer commits on the server stay, and the branch needs a new base", context do
    other_push(context)
    before = main(context)
    assert {12, _} = action(context, ~w(push-main main))
    assert main(context) == before
  end

  test "K23-AC20 a server that refuses the push", context do
    hook = Path.join(context.server, "hooks/pre-receive")
    File.mkdir_p!(Path.dirname(hook))
    File.write!(hook, "#!/bin/sh\necho 'protected branch'; exit 1\n")
    File.chmod!(hook, 0o755)
    before = main(context)
    assert {1, output} = action(context, ~w(push-main main))
    assert output =~ "protected branch"
    assert main(context) == before
  end

  defp pull_request(context) do
    body = Path.join(context.root, "text.md")
    action(context, ["pull-request", "main", "feat/GH-7", "feat: a", body])
  end

  test "K23-AC9 a pull request, and its merge with the expected commit", context do
    assert {0, output} = pull_request(context)
    assert json(output) == %{"commit" => "abc", "pull_request" => "5"}
    assert log(context) =~ "pr merge 5 --squash --match-head-commit #{head(context.work)}"
    refute log(context) =~ "--admin"

    merges = &(log(&1) |> String.split("\n") |> Enum.count(fn line -> line =~ "pr merge" end))
    assert merges.(context) == 1
    assert {0, _} = pull_request(context)
    assert merges.(context) == 1
  end

  test "K23-AC20 a pull request waits for a person, or gets a request for changes", context do
    for state <- ~w(BLOCKED UNSTABLE UNKNOWN) do
      put(context.gh, :merge, state)
      assert {10, _} = pull_request(context)
    end

    put(context.gh, :merge, "BEHIND")
    assert {12, _} = pull_request(context)
    put(context.gh, :review, "CHANGES_REQUESTED")
    assert {11, _} = pull_request(context)
    refute log(context) =~ "pr merge"
    assert length(String.split(log(context), "pr create")) == 2
  end

  defp release(context, version \\ "1.0.0"),
    do: action(context, ["release", "main", version, Path.join(context.root, "text.md")])

  test "K23-AC9 K23-AC25 a release, a stop in the middle, and a second start", context do
    put(context.gh, :stop, "")
    assert {status, _} = release(context)
    assert status != 0
    assert git!(context.server, ~w(rev-parse v1.0.0)) == head(context.work)

    File.rm!(Path.join(context.gh, "stop"))
    assert {0, output} = release(context)
    assert json(output) == %{"commit" => head(context.work), "version" => "1.0.0"}
    assert {0, output} = release(context)
    assert output =~ "already exists"
    assert length(String.split(log(context), "release create")) == 3
  end

  test "a tag on another commit stays, and nothing is pushed", context do
    git!(context.work, ~w(push -q origin main:refs/tags/v1.0.0))
    before = main(context)
    assert {1, output} = release(context)
    assert output =~ "another commit"
    assert {1, _} = release(context, "1.0 --force")
    assert main(context) == before
    assert log(context) == ""
  end

  test "no action starts without the commit of the gate", context do
    before = main(context)
    {_, status} = Koba.Command.run(["sh", @action, "push-main", "main"], cd: context.work)
    assert status != 0 and main(context) == before
  end
end
