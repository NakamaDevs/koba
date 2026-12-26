defmodule Koba.Sessions.TranscriptTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Koba.CheckpointFixture
  import Koba.GitFixture
  import Koba.TranscriptFixture, except: [text: 1, time: 1]

  alias Koba.Sessions.{Checkpoint, Git, Transcript}
  alias Koba.TranscriptFixture

  defp read(text, format \\ :full, options \\ []) do
    format |> Transcript.new(options) |> Transcript.feed(text) |> Transcript.finish()
  end

  defp records(records), do: records |> TranscriptFixture.text() |> read()

  defp app!(root),
    do: repository!(Path.join(root, "app"), "git@github.com:Example/app.git")

  # The format, the raw text, and the result for the first session of the newest checkpoint.
  defp open!(app) do
    {:ok, %{refs: refs}} = Checkpoint.scan(app)
    {:ok, [%{sessions: [session | _], sha: sha}]} = Checkpoint.read(app, [List.last(refs)])
    {:ok, files} = Git.files(app, sha)

    with {:ok, {format, objects}} <- Transcript.source(session, files) do
      raw = raw!(app, objects)
      {format, raw, read(raw, format)}
    end
  end

  defp raw!(app, objects) do
    {:ok, {:ok, raw}} =
      Git.objects(app, fn git -> Transcript.pieces(git, objects, [], &[&2 | &1]) end)

    IO.iodata_to_binary(raw)
  end

  defp prompts(raw, transcript) do
    for %{kind: :prompt} = entry <- transcript.entries,
        do: Transcript.content(raw, transcript.format, entry).text
  end

  describe "the lines" do
    test "K26-AC14 each kind has its number, and the groups add up" do
      transcript = records(TranscriptFixture.records())

      assert transcript.counts == TranscriptFixture.counts()
      assert transcript.counts.groups |> Map.values() |> Enum.sum() == transcript.counts.tools
      assert transcript.lines == length(TranscriptFixture.records())
      assert transcript.left_out == %{broken: 0, unknown: 0, sidechain: 0}
    end

    test "K26-AC16 the entries are in the order of the transcript" do
      transcript = records(TranscriptFixture.records())
      lines = Enum.map(transcript.entries, & &1.line)
      assert lines == Enum.sort(lines)

      assert Enum.map(transcript.entries, &(&1.id || &1.kind)) ==
               [:prompt, :runtime, "msg_1", "call_read", "call_bash", "msg_2"] ++
                 ["call_edit", "call_write", :prompt, :runtime, "msg_3", "call_agent"] ++
                 ["msg_4", "call_skill", "call_entire", "call_mcp", :prompt, "msg_5"]

      assert hd(transcript.entries).time == TranscriptFixture.time(1)
    end

    test "K26-AC16 an entry gives its text, its input, and its result" do
      raw = TranscriptFixture.text(TranscriptFixture.records())
      transcript = read(raw)

      content = fn id ->
        Transcript.content(raw, :full, Enum.find(transcript.entries, &(&1.id == id)))
      end

      assert content.("msg_1") == %{text: "", thinking: "I look first", images: 0}
      assert content.("msg_2") == %{text: "I make the change", thinking: "", images: 0}

      assert content.("call_read") ==
               %{
                 input: %{"file_path" => "a.ex"},
                 result: %{text: "the file", images: 0},
                 error?: false
               }

      assert %{result: %{text: "clean", images: 1}, error?: true} = content.("call_bash")
      assert %{input: %{}, result: nil, error?: false} = content.("call_write")
      assert prompts(raw, transcript) == ["Make the example", "Also add a test", "Look at this"]
    end

    test "a piece can end at each byte" do
      raw = TranscriptFixture.text([human("Grüße 👋", 1), assistant("msg_1", [say("Ça va")], 2)])

      pieces = for <<byte <- raw>>, do: <<byte>>
      state = Enum.reduce(pieces, Transcript.new(:full), &Transcript.feed(&2, &1))
      assert Transcript.finish(state) == read(raw)
      assert prompts(raw, read(raw)) == ["Grüße 👋"]
    end

    test "K26-AC12 unknown and broken lines are counted, and the log has no text of them" do
      secret = "unique-word-of-a-line"

      raw =
        Enum.join([
          line(human("One", 1) |> Map.put("a-new-field", %{"x" => 1})),
          line(%{"type" => "a-new-type", "text" => secret}),
          ~s({"type": "user", "message": "#{secret}\n),
          "\n",
          ~s(["#{secret}"]\n),
          <<255, 254, "\n">>,
          line(%{"type" => "user", "message" => %{"content" => 7}}),
          line(%{"type" => "assistant"}),
          line(assistant("msg_1", [%{"type" => "a-new-block"}, 7, say("Two")], 2)),
          line(assistant("msg_2", [%{"type" => "tool_use", "name" => 7}], 3)),
          # The last line has no newline.
          String.trim(line(human("Three", 4)))
        ])

      log = capture_log(fn -> send(self(), read(raw)) end)
      assert_received transcript

      assert transcript.left_out == %{broken: 3, unknown: 3, sidechain: 0}
      assert transcript.lines == 11
      assert %{prompts: 2, responses: 2, tools: 0} = transcript.counts
      assert prompts(raw, transcript) == ["One", "Three"]
      refute log =~ secret
      refute inspect(transcript) =~ secret
    end

    test "a wrong place gives an error without text" do
      raw = line(human("unique-word", 1))
      entry = %{hd(read(raw).entries) | places: [{0, 20}]}
      error = assert_raise ArgumentError, fn -> Transcript.content(raw, :full, entry) end
      refute Exception.message(error) =~ "unique-word"
    end

    test "K26-AC8 the lines of a subagent are not entries of the session" do
      raw =
        TranscriptFixture.text([
          human("One", 1),
          assistant("msg_1", [call("call_1", "Bash")], 2, %{"isSidechain" => true})
        ])

      assert %{counts: %{tools: 0, responses: 0}, left_out: %{sidechain: 1}} = read(raw)

      assert %{counts: %{tools: 1, responses: 1}, left_out: %{sidechain: 0}} =
               read(raw, :full, subagent: true)
    end
  end

  describe "the title" do
    test "K26-AC3 the last ai-title wins, and then the first prompt" do
      assert records(TranscriptFixture.records()).title == "The last title"

      assert records([
               user("<system-reminder>No</system-reminder>", 1),
               human([image()], 2),
               human("The first\nprompt", 3),
               human("The second prompt", 4),
               title(" "),
               title(7)
             ]).title == "The first prompt"

      assert records([assistant("msg_1", [say("Hello")], 1)]).title == nil
    end
  end

  describe "the files" do
    @describetag :tmp_dir

    test "K26-AC6 three parts lose no line and join no line", %{tmp_dir: root} do
      [one, two, three] = Enum.map(["One", "Two", "Three"], &line(human(&1, 1)))
      app = app!(root)

      # The first part has no newline at its end.
      checkpoint!(app, id(1), [%{id: "a", transcript: [String.trim(one), two, three]}])

      assert {:full, raw, transcript} = open!(app)
      assert raw == one <> two <> three
      assert prompts(raw, transcript) == ["One", "Two", "Three"]
    end

    test "the parts are in the order of their numbers, and an absent part is an error" do
      session = %{agent: "Claude Code", transcript: "0/full.jsonl", compact: nil}
      files = Map.new(1..11, &{"0/full.jsonl.#{String.pad_leading("#{&1}", 3, "0")}", "o#{&1}"})
      files = Map.merge(files, %{"0/full.jsonl" => "o0", "0/full.jsonl.bak" => "x"})

      assert Transcript.source(session, files) == {:ok, {:full, Enum.map(0..11, &"o#{&1}")}}

      assert Transcript.source(session, Map.delete(files, "0/full.jsonl.004")) ==
               {:error, :broken}

      assert Transcript.source(session, Map.delete(files, "0/full.jsonl")) == {:error, :broken}
      assert Transcript.source(session, %{}) == {:error, :absent}
    end

    test "K26-AC7 a checkpoint without prompt.txt has its title and its prompts", %{tmp_dir: root} do
      app = app!(root)
      checkpoint!(app, id(1), [%{id: "a", transcript: line(human("Make it", 1))}])

      assert {:full, raw, %{title: "Make it"} = transcript} = open!(app)
      assert prompts(raw, transcript) == ["Make it"]
    end

    test "the compact format is for another agent, or when there is no full one", %{tmp_dir: root} do
      time = DateTime.to_iso8601(TranscriptFixture.time(1))

      compact =
        TranscriptFixture.text([
          %{
            "v" => 1,
            "type" => "user",
            "ts" => time,
            "content" => [%{"id" => "p", "text" => "Hi"}]
          },
          %{
            "v" => 1,
            "type" => "assistant",
            "id" => "m",
            "ts" => time,
            "content" => [say("Yes")]
          },
          %{
            "v" => 1,
            "type" => "assistant",
            "id" => "m",
            "ts" => time,
            "content" => [
              Map.put(call("c", "Bash", %{"command" => "ls"}), "result", %{
                "output" => "a.ex",
                "status" => "error"
              })
            ]
          }
        ])

      app = app!(root)
      checkpoint!(app, id(1), [%{id: "a", transcript: nil, compact: compact}])
      assert {:compact, raw, transcript} = open!(app)
      assert %{title: "Hi", counts: %{prompts: 1, responses: 1, steps: 0, tools: 1}} = transcript
      assert Enum.all?(transcript.entries, &(&1.time == TranscriptFixture.time(1)))

      assert Transcript.content(raw, :compact, List.last(transcript.entries)) ==
               %{input: %{"command" => "ls"}, result: %{text: "a.ex", images: 0}, error?: true}

      other = %{id: "a", compact: compact, metadata: %{"agent" => "Another"}}
      checkpoint!(app, id(2), [other])
      assert {:compact, ^raw, _} = open!(app)
    end

    test "K26-AC8 a subagent is in the newest checkpoint that has it", %{tmp_dir: root} do
      app = app!(root)
      work = &line(assistant("msg_1", [say(&1)], 1, %{"isSidechain" => true}))
      session = [%{id: "a"}]

      shas =
        checkpoints!(app, [
          {id(1),
           [sessions: session, tasks: %{"call_1" => work.("old"), "call_2" => work.("two")}]},
          {id(2), [sessions: session, tasks: %{"call_1" => work.("new")}]},
          {id(3), [sessions: session]}
        ])

      newest = for number <- 3..1//-1, do: shas[id(number)]

      text = fn call ->
        {:ok, {:full, objects}} = Transcript.subagent(app, newest, call)
        raw = raw!(app, objects)
        [entry] = read(raw, :full, subagent: true).entries
        Transcript.content(raw, :full, entry).text
      end

      assert text.("call_1") == "new"
      assert text.("call_2") == "two"
      assert Transcript.subagent(app, newest, "call_3") == {:error, :absent}
      assert Transcript.subagent(app, newest, "../0") == {:error, :absent}
    end

    test "a part that is not on this computer is an error", %{tmp_dir: root} do
      app = app!(root)
      objects = [String.duplicate("0", 40)]

      assert Git.objects(app, &Transcript.pieces(&1, objects, [], fn _, _ -> [] end)) ==
               {:ok, {:error, :missing}}
    end
  end

  describe "the positions" do
    test "K26-AC5 three checkpoints are marked, and each prompt is there one time", %{} do
      transcript = records(Enum.map(1..6, &human("Prompt #{&1}", &1 * 10)))
      assert transcript.counts.prompts == 6

      at = &TranscriptFixture.time/1

      positions = fn starts ->
        checkpoints =
          for {start, number} <- Enum.with_index(starts, 1),
              do: %{id: number, start: start, time: at.(number * 20 + 5)}

        transcript |> Transcript.positions(checkpoints) |> Enum.map(&elem(&1, 1))
      end

      assert positions.([nil, 2, 4]) == [0, 2, 4]
      # Without a good start, the end of the checkpoint before it gives the place.
      assert positions.([nil, nil, 4]) == [0, 2, 4]
      assert positions.([nil, 2, 99]) == [0, 2, 4]
      # A position never goes back.
      assert positions.([nil, 3, 1]) == [0, 3, 3]

      assert Transcript.positions(%{transcript | format: :compact}, [
               %{id: 1, start: nil, time: at.(25)},
               %{id: 2, start: 5, time: at.(45)}
             ]) == [{1, 0}, {2, 2}]
    end
  end
end
