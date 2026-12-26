defmodule Koba.ProgramTest do
  use ExUnit.Case, async: true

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
      assert result["status"] == 1
      assert result["output"] =~ "only after the check of the evidence"
    end

    test "keeps the end of a long output", context do
      result = run(context, "seq 20000 | sed 's/.*/ñandú/'; echo end")
      assert String.length(result["output"]) == 6000
      assert result["output"] =~ ~r/ñandú\nend\z/
    end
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
