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

    for {name, text} <- [
          number: "",
          state: "OPEN",
          review: "",
          merge: "CLEAN",
          reviews: ~s({"reviewDecision":"","reviews":[]})
        ],
        do: put(gh, name, text)

    File.write!(Path.join(bin, "gh"), """
    #!/bin/sh
    printf '%s\\n' "$*" >> "#{root}/gh.log"
    cd "#{gh}"
    case "$*" in
      "pr list "*) cat number ;;
      "pr create "*) printf 5 > number ;;
      "pr view "*"--json state "*) cat state ;;
      "pr view "*reviewDecision,reviews*) cat reviews ;;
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
    assert {13, output} = action(context, ~w(push-main main))
    assert output =~ "protected branch"
    assert output |> String.trim() |> String.split("\n") |> List.last() =~ "A rule of the server"
    assert main(context) == before
  end

  # A program with the name `ssh` that works without a network. The file `lost` ends the connection
  # with an error after the server took the push, as after a long `pre-push` hook.
  defp ssh!(context, folder) do
    File.mkdir_p!(folder)
    path = Path.join(folder, "ssh")

    File.write!(path, """
    #!/bin/sh
    printf '%s\\n' "$0 $*" >> "#{context.root}/ssh.log"
    for last; do :; done
    sh -c "$last"
    status=$?
    case "$last" in *receive-pack*) [ -e "#{context.root}/lost" ] && exit 255 ;; esac
    exit $status
    """)

    File.chmod!(path, 0o755)
    git!(context.work, ["remote", "set-url", "origin", "ssh://example.test" <> context.server])
    path
  end

  defp ssh_log(context), do: File.read!(Path.join(context.root, "ssh.log"))

  test "K23-AC44 a long push keeps its connection", context do
    ssh!(context, context.bin)
    assert {0, _} = action(context, ~w(push-main main))
    assert ssh_log(context) =~ ~r/ServerAliveInterval=\d+ .*receive-pack/
  end

  test "K23-AC44 the SSH command of the owner stays", context do
    own = ssh!(context, Path.join(context.root, "own"))
    git!(context.work, ["config", "core.sshCommand", own])
    assert {0, _} = action(context, ~w(push-main main))
    assert ssh_log(context) =~ own
    refute ssh_log(context) =~ "ServerAliveInterval"
  end

  test "K23-AC44 a push that ended with an error, but the server has the commit", context do
    delivery(context, ~s({"mode":"solo"}))
    ssh!(context, context.bin)
    File.write!(Path.join(context.root, "lost"), "")
    assert {0, output} = pull_request(context)
    assert output =~ "the server has the commit"
    assert git!(context.server, ~w(rev-parse feat/GH-7)) == head(context.work)
    assert {0, _} = action(context, ~w(push-main main))
    assert main(context) == head(context.work)
    assert {0, _} = release(context)
    assert git!(context.server, ~w(rev-parse v1.0.0)) == head(context.work)
  end

  # The file is on the default branch of the server, and not in the branch of the ticket.
  defp delivery(context, text) do
    git!(context.work, ~w(switch -q main))
    File.mkdir_p!(Path.join(context.work, ".nakama"))
    File.write!(Path.join(context.work, ".nakama/delivery.json"), text)
    git!(context.work, ~w(add -A))
    git!(context.work, ~w(commit -q -m delivery))
    git!(context.work, ~w(push -q origin main))
    git!(context.work, ~w(switch -q feat/GH-7))
    git!(context.work, ~w(merge -q --no-edit main))
  end

  defp review(context, state, changes \\ %{}) do
    review = %{
      author: %{login: "person"},
      authorAssociation: "MEMBER",
      state: state,
      submittedAt: "2026-12-26T10:00:00Z",
      commit: %{oid: head(context.work)}
    }

    Map.merge(review, changes)
  end

  defp reviews(context, decision, reviews),
    do: put(context.gh, :reviews, Jason.encode!(%{reviewDecision: decision, reviews: reviews}))

  defp pull_request(context, more \\ []) do
    body = Path.join(context.root, "text.md")
    action(context, ["pull-request", "main", "feat/GH-7", "feat: a", body | more])
  end

  test "K23-AC36 only solo and agent merge without an approval", context do
    for text <- [~s({"mode":"collaborative"}), ~s({"mode":"new"}), ~s({"mode":1}), "{broken"] do
      delivery(context, text)
      assert {10, output} = pull_request(context)
      assert output =~ "waits for the approval of a person"
      # The word of the step file is only for a repository without a route.
      assert {10, _} = pull_request(context, ["without-approval"])
    end

    refute log(context) =~ "pr merge"
    delivery(context, ~s({"mode":"agent"}))
    assert {0, _} = pull_request(context)
  end

  test "K23-AC36 a repository without a route needs an approval, or its own word", context do
    assert {10, _} = pull_request(context)
    refute log(context) =~ "pr merge"
    assert {0, _} = pull_request(context, ["without-approval"])
  end

  test "K23-AC36 the approval is for this commit, and from a person who can write", context do
    old = %{commit: %{oid: git!(context.work, ~w(rev-parse main))}}
    later = %{submittedAt: "2026-12-26T11:00:00Z"}

    for {decision, reviews} <- [
          {"APPROVED", [review(context, "APPROVED", old)]},
          {"", [review(context, "APPROVED", %{authorAssociation: "NONE"})]},
          {"REVIEW_REQUIRED", [review(context, "APPROVED")]},
          {"", [review(context, "APPROVED"), review(context, "DISMISSED", later)]},
          {"",
           [
             review(context, "APPROVED"),
             review(context, "CHANGES_REQUESTED", %{author: %{login: "other"}})
           ]}
        ] do
      reviews(context, decision, reviews)
      assert {10, _} = pull_request(context)
    end

    refute log(context) =~ "pr merge"

    # GitHub gives no decision when its own rules ask for no approval.
    comment = review(context, "COMMENTED", later)
    reviews(context, "", [review(context, "APPROVED"), comment])
    assert {0, _} = pull_request(context)
  end

  test "K23-AC36 a push to main without a pull request obeys the route", context do
    for text <- [~s({"mode":"collaborative"}), "{broken"] do
      delivery(context, text)
      before = main(context)
      assert {13, output} = action(context, ~w(push-main main))
      assert output =~ ".nakama/delivery.json"
      assert output =~ "pull request"
      assert {13, _} = release(context)
      assert main(context) == before
    end

    refute log(context) =~ "release create"
    delivery(context, ~s({"mode":"solo"}))
    assert {0, _} = action(context, ~w(push-main main))
  end

  test "K23-AC9 a pull request, and its merge with the expected commit", context do
    delivery(context, ~s({"mode":"solo"}))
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
