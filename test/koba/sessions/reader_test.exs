defmodule Koba.Sessions.ReaderTest do
  use Koba.DataCase, async: false

  import ExUnit.CaptureLog
  import Koba.CheckpointFixture, except: [line: 1]
  import Koba.GitFixture
  import Koba.SessionFixture
  import Koba.TranscriptFixture

  alias Koba.Sessions.{Filters, Reader, Readers}

  @moduletag :tmp_dir
  @all Filters.all()

  setup %{tmp_dir: root} do
    app = app!(root)
    start_supervised!(Readers)
    %{app: app}
  end

  defp session!(app, records, options \\ []) do
    checkpoint!(app, id(1), [%{id: "a", transcript: text(records)}], options)
    index!()["a"]
  end

  defp open!(session) do
    {:ok, reader} = Readers.open(session)
    assert_receive {:reader, ^reader, {:ok, about}}, 5000
    {reader, about}
  end

  # Another process that shows a session, until it gets a message
  defp visitor(session) do
    test = self()

    pid =
      spawn_link(fn ->
        {:ok, reader} = Readers.open(session)
        receive do: ({:reader, ^reader, _result} -> send(test, {:open, self(), reader}))
        receive do: (:end -> :ok)
      end)

    assert_receive {:open, ^pid, reader}, 5000
    {pid, reader}
  end

  defp prompts(count), do: for(n <- 1..count, do: human("Prompt #{n}", n))

  test "gives pages of 50 items, forward and back", %{app: app} do
    {reader, about} = app |> session!(prompts(120)) |> open!()
    assert about.total == 121
    assert about.counts["prompts"] == 120

    {:ok, one} = Reader.page(reader, @all, {:from, 0})
    assert [%{kind: :checkpoint}, %{kind: :prompt, text: "Prompt 1"} | _] = one.items
    assert {length(one.items), one.earlier, one.later} == {50, 0, 71}

    {:ok, two} = Reader.page(reader, @all, {:from, 50})
    assert {hd(two.items).text, two.earlier, two.later} == {"Prompt 50", 50, 21}

    {:ok, back} = Reader.page(reader, @all, {:before, 60})
    assert {hd(back.items).n, List.last(back.items).n} == {10, 59}
    assert {back.earlier, back.later} == {10, 61}

    # The count is for the entries of the selection only.
    assert {:ok, %{items: [_], earlier: 0, later: 0}} =
             Reader.page(reader, ["checkpoints"], {:from, 0})
  end

  test "K26-AC14 each filter shows its number of items", %{app: app} do
    {reader, about} = app |> session!(records()) |> open!()
    count = fn names -> length(elem(Reader.page(reader, names, {:from, 0}), 1).items) end

    for name <- @all -- ~w(steps responses),
        do: assert({name, count.([name])} == {name, about.counts[name]})

    # A step also needs the responses.
    assert count.(["steps"]) == 0
    assert count.(["responses"]) == about.counts["responses"] - about.counts["steps"]
    assert count.(["responses", "steps"]) == about.counts["responses"]

    assert Filters.tools() |> Enum.map(&about.counts[&1]) |> Enum.sum() == about.tools
    # A call that is in a group and also uses Entire is there one time.
    assert count.(["bash", "entire"]) == 3
  end

  test "K26-AC5 and K26-AC17 marks each checkpoint, with its commits and files", %{app: app} do
    all = prompts(6)

    shas =
      checkpoints!(
        app,
        for {n, lines, start} <- [{1, 2, nil}, {2, 4, 2}, {3, 6, 4}] do
          metadata = %{
            "created_at" => DateTime.to_iso8601(time(lines)),
            "checkpoint_transcript_start" => start,
            "files_touched" => ["file#{n}.ex"]
          }

          {id(n),
           sessions: [%{id: "a", transcript: text(Enum.take(all, lines)), metadata: metadata}]}
        end
      )

    commit!(app, "two\n\nRefs #7\n\nEntire-Checkpoint: #{id(2)}")
    head = git!(app, ~w(rev-parse HEAD))
    {reader, about} = open!(index!()["a"])

    {:ok, page} = Reader.page(reader, @all, {:from, 0})
    texts = Enum.map(page.items, &(&1[:text] || &1.checkpoint))

    assert texts ==
             [id(1), "Prompt 1", "Prompt 2", id(2), "Prompt 3", "Prompt 4", id(3)] ++
               ["Prompt 5", "Prompt 6"]

    assert [_, %{n: 3, order: 2, files: ["file2.ex"], commits: [commit]} = two, _] =
             about.checkpoints

    assert commit == %{sha: head, tickets: ["7"]}
    assert two.sha == shas[id(2)]
  end

  test "K26-AC16 a call has its content only when it is open", %{app: app} do
    {reader, _} = app |> session!(records()) |> open!()
    {:ok, closed} = Reader.page(reader, ["bash"], {:from, 0})

    assert [%{about: "git status", open?: false, input: nil, result: nil, n: n} | _] =
             closed.items

    {:ok, item} = Reader.item(reader, n, true)
    assert item.input.text == "command: git status"
    assert %{text: "clean", images: 1, cut?: false} = item.result
    assert item.error?

    {:ok, open} = Reader.page(reader, ["bash", "prompts"], {:from, 0}, true)
    assert Enum.all?(open.items, &(&1.kind == :prompt or &1.open?))
    assert Reader.item(reader, 9999, true) == {:error, :absent}
  end

  test "a text has at most 64 KB, and ends with a full character", %{app: app} do
    long = String.duplicate("é", 40_000)

    records = [
      human("x" <> long, 1),
      assistant("msg_1", [call("c", "Bash", %{"command" => "a\nb"})], 2),
      result("c", long, 3)
    ]

    {reader, _} = app |> session!(records) |> open!()
    {:ok, %{items: [prompt]}} = Reader.page(reader, ["prompts"], {:from, 0})
    assert prompt.cut? and String.valid?(prompt.text) and byte_size(prompt.text) == 65_535

    {:ok, %{items: [call]}} = Reader.page(reader, ["bash"], {:from, 0}, true)
    assert call.input == %{text: "command:\na\nb\n", cut?: false}
    assert call.result.cut? and byte_size(call.result.text) == 65_536
  end

  test "K26-AC8 opens a subagent, also from an older checkpoint", %{app: app} do
    inside = [
      user("Look", 1, %{"isSidechain" => true}),
      assistant("m1", [call("in", "Read", %{"file_path" => "b.ex"})], 2, %{"isSidechain" => true}),
      result("in", "inner result", 3, %{})
    ]

    checkpoint!(app, id(1), [%{id: "a", transcript: text(records())}],
      tasks: %{"call_agent" => text(inside)}
    )

    checkpoint!(app, id(2), [%{id: "a", transcript: text(records())}])
    {reader, _} = open!(index!()["a"])
    {:ok, %{items: [agent]}} = Reader.page(reader, ["subagents"], {:from, 0})

    assert {:ok, %{items: [prompt, response, call]} = page} =
             Reader.subagent(reader, agent.n, {:from, 0}, [])

    assert {prompt.text, response.text, call.open?} == {"Look", "", false}
    assert {page.earlier, page.later} == {0, 0}

    assert {:ok, %{items: [_, _, %{result: %{text: "inner result"}}]}} =
             Reader.subagent(reader, agent.n, {:from, 0}, [call.n])

    # A tool call is not a subagent.
    assert Reader.subagent(reader, 0, {:from, 0}, []) == {:error, :absent}
  end

  test "K26-AC8 a subagent without a file, and K26-AC22 a missing object", %{app: app} do
    session = session!(app, records())
    {reader, _} = open!(session)
    {:ok, %{items: [agent]}} = Reader.page(reader, ["subagents"], {:from, 0})
    assert Reader.subagent(reader, agent.n, {:from, 0}, []) == {:error, :absent}

    gone = %{session | id: session.id + 1_000_000}
    {:ok, reader} = Readers.open(gone)
    monitor = Process.monitor(reader)
    assert_receive {:reader, ^reader, {:error, :missing}}, 5000
    assert_receive {:DOWN, ^monitor, :process, ^reader, :normal}
    assert Reader.page(reader, @all, {:from, 0}) == {:error, :closed}
  end

  test "two sessions can be open, and an unused one gives its place", %{app: app} do
    checkpoint!(app, id(1), for(name <- ~w(a b c), do: %{id: name, transcript: text(prompts(1))}))
    sessions = index!()
    {one, reader} = visitor(sessions["a"])
    {_two, _} = visitor(sessions["b"])

    # A second page of the same session needs no place.
    assert {_, ^reader} = visitor(sessions["a"])
    send(one, :end)
    assert Readers.open(sessions["c"]) == {:error, :busy}
  end

  test "a new session takes the place of one that no page shows", %{app: app} do
    checkpoint!(app, id(1), for(name <- ~w(a b c), do: %{id: name, transcript: text(prompts(1))}))
    sessions = index!()
    {reader, _} = open!(sessions["a"])
    visitor(sessions["b"])
    monitor = Process.monitor(reader)

    Reader.leave(reader)
    {_, _} = open!(sessions["c"])
    assert_receive {:DOWN, ^monitor, :process, ^reader, :shutdown}
  end

  test "K26-AC24 the process ends after the last page", %{app: app} do
    Application.put_env(:koba, :reader_rest, 0)
    on_exit(fn -> Application.delete_env(:koba, :reader_rest) end)

    session = session!(app, prompts(1))
    {pid, reader} = visitor(session)
    {_other, ^reader} = visitor(session)
    monitor = Process.monitor(reader)

    send(pid, :end)
    {^reader, _} = open!(session)
    refute_received {:DOWN, ^monitor, :process, ^reader, _}

    stop_supervised!(Readers)
    assert_receive {:DOWN, ^monitor, :process, ^reader, _}
    start_supervised!(Readers)

    {pid, reader} = visitor(session)
    monitor = Process.monitor(reader)
    send(pid, :end)
    assert_receive {:DOWN, ^monitor, :process, ^reader, :normal}
  end

  test "K26-AC12 the log and a crash report have no text", %{app: app} do
    session = session!(app, [human("unique-word", 1)])

    log =
      capture_log(fn ->
        {reader, _} = open!(session)
        refute inspect(:sys.get_status(reader), limit: :infinity) =~ "unique-word"

        # An error in a page keeps the reader.
        assert Reader.page(reader, nil, {:from, 0}) == {:error, :failed}

        # No message makes this error. It shows what the report of each other one has.
        :sys.replace_state(reader, &%{&1 | pages: nil})
        monitor = Process.monitor(reader)
        Reader.join(reader)
        assert_receive {:DOWN, ^monitor, :process, ^reader, _}
      end)

    assert log =~ "failed" and log =~ "terminating"
    refute log =~ "unique-word"
  end

  test "K26-AC12 the print of a session has no title and no ID of the agent" do
    text = inspect(%Koba.Sessions.Session{id: 7, title: "unique-word", session: "secret-id"})
    assert text =~ "id: 7"
    refute text =~ "unique-word"
    refute text =~ "secret-id"
  end

  test "the default filters are in the database, and an unknown name is not" do
    assert Filters.default() == ~w(prompts responses checkpoints subagents)
    Filters.save(["bash", "prompts", "<script>"])
    assert Filters.default() == ["prompts", "bash"]
    Filters.save([])
    assert Filters.default() == []
  end
end
