defmodule Koba.QuestionsTest do
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.{GitFixture, Work}
  alias Koba.Work.{Events, Question, Questions, Run}

  @examples "test/support/questions.json" |> File.read!() |> Jason.decode!()

  setup do
    %{root: agents!()}
  end

  defp ticket(number \\ 7) do
    %{
      repository: "example/repo",
      number: number,
      title: "Export",
      url: "https://example.test/7",
      work: [],
      parts: [],
      step: %{number: 3}
    }
  end

  # An agent that asks and stops.
  defp asked(root, place \\ "headless", questions \\ [%{}]) do
    ask!(root, questions)
    {:ok, run} = Work.start(ticket(), %{"place" => place})

    if place == "headless" do
      {wait_for(run.id, &(&1.cost > 0)), Questions.open(run)}
    else
      wait_for(run.id, & &1.session)
      {look_for(run.id, &(&1.state == "waits")), Questions.open(run)}
    end
  end

  defp again(root, id),
    do: File.rm!(Path.join(root, "asked.json")) && wait_for(id, &(&1.cost > 0.3))

  # Runs the program `ask` on a file, in a folder as a worktree.
  defp program(folder, content) do
    program = Path.join(folder, "event.pl")
    File.cp!(Application.app_dir(:koba, "priv/work/event.pl"), program)
    file = Path.join(folder, "ask.json")
    File.write!(file, content)
    {output, status} = Koba.Command.run(["perl", program, "ask", file])
    lines = folder |> Path.join("events.jsonl") |> File.read()
    {output, status, lines}
  end

  test "K21-AC5 both checks give the same result for each example", %{root: root} do
    @examples
    |> Enum.with_index()
    |> Task.async_stream(
      fn {%{"name" => name, "data" => data, "errors" => errors}, index} ->
        folder = Path.join(root, "example-#{index}")
        File.mkdir_p!(folder)
        {output, status, lines} = program(folder, Jason.encode!(data))

        if errors == [] do
          assert {name, {:ok, [_ | _]}} = {name, Question.check(data)}
          assert {^name, 0, {:ok, _}} = {name, status, lines}
        else
          assert {name, {:error, ^errors}} = {name, Question.check(data)}
          # The last line says what to do.
          found = output |> String.split("\n", trim: true) |> Enum.drop(-1)
          assert {name, found} == {name, errors}
          assert {name, true, {:error, :enoent}} == {name, status != 0, lines}
        end
      end,
      timeout: 30_000
    )
    |> Stream.run()
  end

  test "K21-AC5 a file that is too large, or is no JSON", %{root: root} do
    assert {"The file has more than 16 KB\n", status, {:error, :enoent}} =
             program(root, String.duplicate(" ", 16 * 1024 + 1))

    assert status != 0
    assert {"The file is not JSON" <> _, _, {:error, :enoent}} = program(root, "{")
  end

  test "K21-AC5 an agent that forgets a part gets its name, and Koba gets no question", %{
    root: root
  } do
    answers = [%{"name" => "A", "can_undo" => true}, %{"name" => "CSV", "result" => "B"}]
    {run, questions} = asked(root, "headless", [%{"answers" => answers}])
    assert questions == [] and Work.phase(run, []) == :message
    assert read(root, "ask.log") =~ "questions[0].answers[0].result is missing\n"
    assert read(root, "ask.log") =~ "questions[0].answers[1].can_undo is missing\n"
    refute read(root, "ask.status") == "0\n"
  end

  test "K21-AC4 a file of the server gets its commit, and another one only its path", %{
    root: root
  } do
    instructions!(root, %{"docs/a.md" => "a", "docs/b.md" => "b"})
    clone = Path.join(root, "workspace/repo")
    folder = Path.join(clone, ".worktrees/old")
    GitFixture.git!(clone, ~w(worktree add -q -b fix/7-old .worktrees/old origin/main))
    commit = String.trim(GitFixture.git!(folder, ~w(rev-parse HEAD)))
    File.write!(Path.join(folder, "docs/b.md"), "changed")
    File.write!(Path.join(folder, "new.md"), "new")
    GitFixture.git!(folder, ["add", "new.md"])
    GitFixture.git!(folder, ["commit", "-q", "-m", "new"])
    File.write!(Path.join(root, "worktree"), folder <> "\n")

    fact = &%{"text" => "A fact", "file" => &1, "commit" => String.duplicate("a", 40)}
    files = Enum.map(~w(docs/a.md docs/b.md new.md docs), fact)
    data = %{questions: [Map.put(question(), "facts", files)]}
    assert {_, 0, {:ok, line}} = program(root, Jason.encode!(data))

    {:ok, [parts]} = line |> Jason.decode!() |> Question.check()
    assert Enum.map(parts["facts"], & &1["commit"]) == [commit, nil, nil, nil]

    data = %{questions: [Map.put(question(), "facts", [fact.("gone.md")])]}
    assert {output, _, _} = program(root, Jason.encode!(data))
    assert output =~ "questions[0].facts[0].file does not exist in the worktree"
  end

  test "K21-AC4 the agent knows how to ask, and may do it", %{root: root} do
    {run, [question]} = asked(root)
    assert {question.step, question.state, question.number} == {7, "open", "7"}
    assert question.parts["recommended"]["answer"] == "CSV"
    # The list of what the agent did has only the text.
    event = Enum.find(run.events, &(&1["event"] == "ask"))
    assert event["text"] == "Which format does the export use?"
    refute event["questions"]

    settings = root |> read("home/.koba/runs/#{run.id}/settings.json") |> Jason.decode!()
    assert Enum.any?(settings["permissions"]["allow"], &(&1 =~ "/#{run.id}/ask:*)"))

    prompt = read(root, "claude.prompt")
    assert prompt =~ "/.koba/runs/#{run.id}/ask FILE"
    assert prompt =~ "only for a real decision"
    refute prompt =~ "End with one clear question"

    # The example in the instructions is a good one.
    [example] = Regex.run(~r/^\{"questions".*?^\}\]\}/ms, prompt)
    assert {:ok, [_]} = example |> Jason.decode!() |> Question.check()
  end

  test "K21-AC6 K21-AC9 one answer continues the conversation, and a second one does nothing", %{
    root: root
  } do
    {run, [question]} = asked(root)
    assert :ok = Work.answer(question.id, "CSV")
    again(root, run.id)

    assert read(root, "claude.args") =~ "--resume\n#{run.id}\n"
    prompt = read(root, "claude.prompt")
    assert prompt =~ "Question: Which format does the export use?\nAnswer: CSV"

    assert [%{state: "answered", answer: "CSV", closed_by: "answer", closed_at: %DateTime{}}] =
             Questions.answers(run)

    assert {:error, "This question already has an answer: CSV"} = Work.answer(question.id, "JSON")
    assert Work.get(run.id).cost == 0.5
    assert Work.asking() == %{}
  end

  test "K21-AC3 a quick answer waits for the end of the program, and the old message stays away",
       %{
         root: root
       } do
    File.write!(Path.join(root, "linger"), "")
    ask!(root)
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    run = look_for(run.id, &(&1.state == "waits"))
    assert run.cost == 0.0
    [question] = Questions.open(run)
    assert :ok = Work.answer(question.id, "CSV")
    # The first program ended before the second one started, so nothing writes the message again.
    assert %{cost: 0.25, message: nil} = Work.get(run.id)
    again(root, run.id)
  end

  test "K21-AC7 the last answer sends all of them", %{root: root} do
    {run, [first, second]} =
      asked(root, "headless", [%{}, %{"question" => "Is the old export still necessary?"}])

    assert {:ok, :selected} = Work.answer(first.id, "JSON")
    assert {:ok, :selected} = Work.answer(first.id, "CSV")
    assert Work.get(run.id).state == "waits"
    assert Questions.get(first.id).selected == "CSV"

    assert :ok = Work.answer(second.id, "Only until June")
    again(root, run.id)
    prompt = read(root, "claude.prompt")
    assert prompt =~ "Question: Which format does the export use?\nAnswer: CSV\n\n"

    assert prompt =~
             "Question: Is the old export still necessary?\n" <>
               "Answer (the words of the owner): Only until June"

    assert [%{answer: "CSV"}, %{answer: "Only until June"}] = Questions.answers(run)
  end

  test "K21-AC6 an answer in Rex goes to the terminal", %{root: root} do
    {run, [question]} = asked(root, "rex")
    assert :ok = Work.answer(question.id, "CSV")
    assert read(root, "rex.log") =~ "send -s session:1 -b block:1 -- The owner answered."
    assert %{state: "working", message: nil} = Work.get(run.id)
    assert [%{answer: "CSV"}] = Questions.answers(run)
  end

  test "K21-AC10 an answer that does not arrive leaves the question open", %{root: root} do
    {run, [question]} = asked(root, "rex")
    File.write!(Path.join(root, "deaf"), "")
    assert {:error, "Error: the server does not answer"} = Work.answer(question.id, "CSV")
    assert [%{state: "open", answer: nil}] = Questions.open(run)
    assert Work.get(run.id).state == "waits"

    # The session closed, and Rex cannot make a new one.
    File.write!(Path.join(root, "closed"), "")
    File.write!(Path.join(root, "refuse"), "")
    look_for(run.id, & &1.finished_at)
    assert :ok = Work.answer(question.id, "CSV")
    run = wait_for(run.id, &(&1.state == "failed"))
    assert run.message =~ "no Rex server"
    assert [%{state: "open", answer: nil, closed_by: nil}] = Questions.open(run)
    assert Work.phase(run, Questions.open(run)) == :decision
  end

  test "K21-AC10 a headless program that ends before it reads the answer", %{root: root} do
    {run, [question]} = asked(root)
    File.rm_rf!(Path.join([root, "workspace/repo", run.folder]))
    assert :ok = Work.answer(question.id, "CSV")
    run = wait_for(run.id, &(&1.state == "failed"))
    assert run.message =~ "is gone"
    assert [%{state: "open"}] = Questions.open(run)
  end

  test "K21-AC11 a message, a stop, and a new agent close the question", %{root: root} do
    {run, [question]} = asked(root)
    assert :ok = Work.say(run, "9", "Use both")
    again(root, run.id)

    assert %{state: "closed", closed_by: "message", answer: "Go to step 9: Use both"} =
             Questions.get(question.id)

    assert {:error, "This question is closed"} = Work.answer(question.id, "CSV")

    ask!(root)
    assert :ok = Work.say(run, nil, "Ask again")
    wait_for(run.id, &(&1.cost > 0.7))
    [question] = Questions.open(run)
    assert :ok = Work.stop(run)
    assert %{state: "closed", closed_by: "stop"} = Questions.get(question.id)

    ask!(root)
    assert :ok = Work.say(run, nil, "Ask again")
    run = wait_for(run.id, &(&1.cost > 0.9))
    [question] = Questions.open(run)
    # An agent that ended leaves its question open, and a new one closes it.
    Work.update(run, state: "ended", finished_at: DateTime.utc_now(:second))
    assert %{texts: [_]} = Work.asking()[{"example/repo", "7"}]
    {:ok, new} = Work.start(ticket(), %{"place" => "headless"})
    assert %{state: "closed", closed_by: "agent"} = Questions.get(question.id)
    wait_for(new.id, &(&1.cost > 0))
    assert Work.asking() == %{}

    assert ["agent", "stop", "message"] =
             "Example/Repo" |> Questions.of_ticket(7) |> Enum.map(& &1.closed_by)
  end

  test "K21-AC11 an answer in the terminal, and only for an earlier question", %{root: root} do
    {run, [question]} = asked(root, "rex")
    events = Path.join(root, "home/.koba/runs/#{run.id}/events.jsonl")
    line = &(Jason.encode!(&1) <> "\n")
    File.write!(events, line.(%{event: "UserPromptSubmit", text: "CSV, please"}), [:append])
    run = Work.Server.read(run)

    assert {run.state, run.message} == {"working", nil}

    assert %{state: "closed", closed_by: "terminal", answer: "CSV, please"} =
             Questions.get(question.id)

    # A second read of old lines changes nothing.
    [ask] =
      for {:ask, _, _, _} = ask <- Events.changes(File.read!(events), %Run{}).questions, do: ask

    Questions.record(run, [ask, {:close, elem(ask, 1), "old"}])
    assert [%{closed_by: "terminal"}] = Questions.of_ticket("example/repo", 7)
  end

  test "K21-AC11 a second call of ask replaces the first one" do
    line = &(Jason.encode!(Map.merge(%{event: "ask", questions: [question()]}, &1)) <> "\n")
    prompt = Jason.encode!(%{event: "UserPromptSubmit", text: "Go"}) <> "\n"
    run = %Run{state: "working", place: "headless", step: 4}
    text = prompt <> line.(%{}) <> line.(%{}) <> line.(%{questions: [%{}]})

    assert [{:close, 1, "Go"}, {:ask, 2, 4, [_]}, {:ask, 3, 4, [_]}] =
             Events.changes(text, run).questions

    {:ok, run} = insert(run)
    Questions.record(run, Events.changes(text, run).questions)
    assert [%{line: 3}] = Questions.open(run)

    assert ["replaced"] =
             for(%{state: "closed"} = q <- Questions.of_ticket("a/b", 1), do: q.closed_by)

    # The agent did not stop yet.
    assert Work.asking() == %{}
    assert {:error, "The agent works now" <> _} = Work.answer(hd(Questions.open(run)).id, "CSV")
  end

  defp insert(run) do
    Repo.insert(%{
      run
      | id: Ecto.UUID.generate(),
        repository: "a/b",
        number: "1",
        title: "A",
        clone: "a",
        folder: "a",
        branch: "a",
        started_at: ~U[2026-12-26 08:00:00Z],
        changed_at: ~U[2026-12-26 08:00:00Z]
    })
  end

  test "K21-AC12 a question only in the text stays a message", %{root: _root} do
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    run = wait_for(run.id, &(&1.cost > 0))
    assert run.message == "Which color?"
    assert Questions.open(run) == []
    assert Work.phase(run, []) == :message
  end

  test "K21-AC13 the state for the owner" do
    question = [%Question{}]
    phase = fn state, step, open -> Work.phase(%Run{state: state, step: step}, open) end

    for state <- ~w(starting working), do: assert(phase.(state, 15, question) == :works)
    assert phase.("asks", 7, []) == :decision

    for state <- ~w(waits ended interrupted failed),
        do: assert(phase.(state, 15, question) == :decision)

    assert phase.("waits", 15, []) == :test
    assert phase.("waits", 20, []) == :done
    assert phase.("waits", nil, []) == :message

    for state <- ~w(failed stopped interrupted ended),
        do: assert("#{phase.(state, 20, [])}" == state)
  end

  test "K21-AC16 the question is open after a new start of Koba", %{root: root} do
    {run, [question]} = asked(root)
    :ok = stop_supervised(Work.Server)
    start_supervised!({Work.Server, tick: nil})
    run = Work.get(run.id)
    assert {run.state, run.message} == {"interrupted", "Which color?"}
    assert %{questions: [%{state: "open"}]} = Work.asking()[{"example/repo", "7"}]

    assert :ok = Work.answer(question.id, "CSV")
    again(root, run.id)
    assert read(root, "claude.args") =~ "--resume\n#{run.id}\n"
  end
end
