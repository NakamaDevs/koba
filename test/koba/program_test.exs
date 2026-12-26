defmodule Koba.ProgramTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture, only: [git!: 2]
  import Koba.ProgramFixture

  setup :context

  describe "a program of a repository" do
    test "K23-AC4 gets a handoff from its status", context do
      result = run(context, "echo one; mise run verify")
      assert %{"exit" => 0, "status" => 0, "clean" => true, "output" => "one"} = result
      assert result["commit"] == head(context)
      assert result["handoff"]["result"] == "done"
      assert [%{"command" => "echo one; mise run verify"}] = result["handoff"]["evidence"]
    end

    test "K23-AC6 a failure has the status and the last lines, without a key", context do
      key = "ghp_" <> String.duplicate("a", 30)
      result = run(context, ["echo #{key}; echo 'It broke' >&2; exit 7", "echo never"])
      assert %{"exit" => 7, "status" => 7, "output" => "[removed]\nIt broke"} = result
      assert [%{"status" => 7}] = result["programs"]
      assert result["handoff"]["result"] == "failed"
      assert summary(result) =~ "ended with status 7. It broke"
      refute summary(result) =~ key
    end

    test "runs in the folder of each part, and can read the input", context do
      commit(context.work, "apps/web/b.txt", "b\n")
      read = ~S[perl -MJSON::PP -0777 -ne 'print decode_json($_)->{ticket}{title}' "$KOBA_INPUT"]
      result = run(context, [{".", "basename $PWD"}, {"apps/web", "basename $PWD; " <> read}])
      assert result["output"] == "work\nweb\nSearch all links"
      assert run(context, {"gone", "true"})["status"] == 1
    end

    test "can write its own handoff, and the status decides", context do
      own = fn text -> "printf '%s' '#{text}' > \"$KOBA_HANDOFF\"" end
      good = own.(~s({"result":"done","summary":"Version 2","commit":"abc"}))
      assert %{"commit" => "abc", "handoff" => %{"summary" => "Version 2"}} = run(context, good)
      assert run(context, good <> "; exit 3")["handoff"]["result"] == "failed"
      assert run(context, own.(~s({"result":"failed","summary":"No"})))["exit"] == 1

      for bad <- [~s({"result":"done"}), "no", "[]"] do
        result = run(context, own.(bad))
        assert result["exit"] == 1 and result["status"] == 1
        assert summary(result) =~ "The handoff of the program is wrong"
      end
    end

    test "K23-AC11 a file or a commit that changed is not clean", context do
      refute run(context, "echo new > new.txt")["clean"]
      refute run(context, "rm new.txt")["clean"]
      refute run(context, "git commit -q --allow-empty -m other")["clean"]
      assert run(context, "true")["clean"]
    end

    test "K23-AC15 cannot start an action of Koba without the check", context do
      result = run(context, "koba:push-main")
      assert result["status"] == 13
      assert result["output"] =~ "only after the check of the evidence"
    end

    test "keeps the end of a long output", context do
      result = run(context, "seq 20000 | sed 's/.*/ñandú/'; echo end")
      assert String.length(result["output"]) == 6000
      assert result["output"] =~ ~r/ñandú\nend\z/
    end
  end

  describe "an action" do
    setup context do
      git!(context.work, ~w(fetch -q origin))
      commit(context.work, "apps/web/a.txt", "code")
      :ok
    end

    # The yes of the owner stands for the evidence, which has its own tests.
    defp act(context, step, program, action, input \\ %{}) do
      yes = %{action: action, commit: head(context)}

      input =
        Map.merge(
          %{
            step: step,
            ticket: %{number: "7", reference: "#7", title: "Search all links"},
            base: "refs/remotes/origin/main",
            checks: nil,
            owner_yes: yes
          },
          input
        )

      run(context, program, input)
    end

    test "K23-AC9 a program of a part runs in its folder, after the check", context do
      result =
        act(
          context,
          17,
          {"apps/web", "pwd; echo $KOBA_COMMIT"},
          "apps/web: pwd; echo $KOBA_COMMIT"
        )

      assert result["status"] == 0
      assert result["output"] =~ ~r{/work/apps/web\n#{head(context)}\z}
      assert %{"result" => "done", "owner" => true} = result["proof"]
    end

    test "K23-AC10 without the evidence nothing starts", context do
      result = act(context, 17, "touch '#{context.root}/shipped'", "another action")
      assert result["proof"]["result"] == "missing"
      assert summary(result) =~ "Koba did not start this: Step 3 has no criterion"
      refute File.exists?(Path.join(context.root, "shipped"))
    end

    test "the status of an action is the status of its step", context do
      assert %{"status" => 12} = act(context, 12, "exit 12", "exit 12")
    end

    test "a push gives its commit", context do
      result = act(context, 12, "koba:push-main", "koba:push-main")
      assert {result["status"], result["commit"]} == {0, head(context)}
      assert git!(context.server, ~w(rev-parse main)) == head(context)
    end

    test "K23-AC36 only a pull request takes the word of the repository", context do
      word = "koba:pull-request without-approval"
      assert %{"status" => 1} = result = act(context, 12, word, word)
      # The false GitHub gives no pull request, so the action did start.
      assert result["output"] =~ "GitHub shows no pull request"
      word = "koba:push-main without-approval"
      # No session can correct the word of the default branch.
      assert %{"status" => 13} = result = act(context, 12, word, word)
      assert result["output"] =~ "Koba does not know"
    end

    test "K23-AC45 a rule of the repository has its own status and only its reason", context do
      text = "echo 'The rule needs an approval'; exit 13"
      assert %{"status" => 13} = result = act(context, 12, text, text)
      assert summary(result) == "The rule needs an approval"
      assert %{"status" => 13} = run(context, text)
    end

    test "a release needs a version in the changelog that the server does not have", context do
      release = fn -> act(context, 16, "koba:release", "koba:release") end
      assert %{"status" => 20} = result = release.()
      assert summary(result) =~ "CHANGELOG.md has no version"

      commit(
        context.work,
        "CHANGELOG.md",
        "# Log\n\n## [Unreleased]\n\n- New\n\n## [1.0.0]\n\n- Old\n"
      )

      assert summary(release.()) =~ "changes that are in no version"

      commit(
        context.work,
        "CHANGELOG.md",
        "# Log\n\n## [Unreleased]\n\n## [1.1.0]\n\n- New\n\n## [1.0.0]\n"
      )

      git!(context.work, ~w(push -q origin main:refs/tags/v1.1.0))
      assert summary(release.()) =~ "already has version 1.1.0, with other content"

      git!(context.work, ~w(push -q origin :refs/tags/v1.1.0))
      result = release.()
      assert {result["status"], result["version"]} == {0, "1.1.0"}
      assert read_file(context, "attempt/notes.md") == "- New\n\n"
      assert git!(context.server, ~w(rev-parse v1.1.0)) == head(context)
    end

    defp read_file(context, name), do: File.read!(Path.join(context.run, name))
  end

  test "K23-AC25 a step goes on when Koba is off", context do
    # Erlang ignores this signal for its programs, and a terminal does not.
    default = ~S($SIG{PIPE} = "DEFAULT"; exec @ARGV)
    event = Path.join(context.run, "event.pl")
    digests = Path.join(context.root, "digests.json")
    File.write!(digests, ~s({"commit": "a", "files": {}}))
    File.write!(Path.join(Path.dirname(event), "koba"), "1 run")
    command = ["-e", default, "perl", event, "review", digests]
    assert {"", 0} = System.cmd("perl", command, stderr_to_stdout: true)
  end

  test "the text is clean in the same way as in Koba.Tasks.Checks", context do
    for text <- [
          "token=abcdefghijk",
          "Authorization: Bearer abcdefghijkl",
          "https://me:secret@example.test/x",
          "sk-abcdefghijklmnop and lin_api_abcdefghijklmnop",
          "api_key: 'short'",
          "a plain line"
        ] do
      write(context.root, "text", text)
      result = run(context, "cat '#{context.root}/text'")
      assert result["output"] == Koba.Tasks.Checks.clean(text)
    end
  end

  describe "step 1" do
    test "saves the ticket with its comments", context do
      ticket = %{
        reference: "#7",
        title: "Search all links",
        body: "Añade it",
        comments: [%{author: "someone", body: "Also the old ones"}]
      }

      others = [%{reference: "#8", title: "Remove the old links"}]
      result = run(context, "koba:ticket", %{step: 1, ticket: ticket, others: others})
      assert result["status"] == 0
      text = File.read!(Path.join(context.run, "ticket.md"))
      assert text =~ "# #7: Search all links"
      assert text =~ "Añade it"
      assert text =~ "## Comment of someone\n\nAlso the old ones"
    end

    test "gives a ticket without a text, or a second one, to Claude", context do
      empty = %{reference: "#7", title: "Search", body: " \n", comments: []}
      assert run(context, "koba:ticket", %{step: 1, ticket: empty})["status"] == 20

      others = [%{reference: "#8", title: "search all: Links!"}]
      result = run(context, "koba:ticket", %{step: 1, others: others})
      assert result["status"] == 20
      assert summary(result) =~ "#8 search all: Links!"
    end
  end

  test "step 20 makes the report from the handoffs", context do
    input = %{
      step: 20,
      parts: %{
        "7" => %{summary: "Search finds all links", questions: [%{question: "Also old ones?"}]},
        "11" => "missing",
        "19" => %{summary: "Looked", evidence: [%{text: "The page shows 3 links"}]}
      },
      proofs: %{
        "12" => %{
          action: "koba:push-main",
          commit: "abcdef0123456",
          result: "done",
          conditions: [%{name: "checks", ok: true}]
        }
      }
    }

    result = run(context, "koba:report", input)
    assert result["status"] == 0
    assert summary(result) == "The report is ready. Open questions: 1."

    for text <- [
          "# Report for #7: Search all links",
          "- Step 7: Search finds all links",
          "- Step 12: `koba:push-main` at `abcdef0123`: done",
          "  - checks: complete",
          "- The page shows 3 links",
          "- Also old ones?"
        ],
        do: assert(result["report"] =~ text)
  end
end
