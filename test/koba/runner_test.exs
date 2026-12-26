defmodule Koba.RunnerTest do
  @moduledoc "A run goes from step to step. See `docs/specs/k23-steps-to-the-end.md`."
  use Koba.DataCase, async: false

  import Koba.AgentFixture
  import Koba.GitFixture, only: [git!: 2]

  alias Koba.{Repo, Work}
  alias Koba.Work.{Attempt, Attempts, Decision, Questions, Rex, Runner, Server, Steps}

  @moduletag timeout: 120_000

  setup do
    root = agents!()
    source = Path.join(root, "source")
    clone = Path.join(root, "workspace/repo")

    for folder <- [source, clone],
        {key, value} <- [
          {"user.name", "Synthetic"},
          {"user.email", "synthetic@example.test"},
          {"commit.gpgsign", "false"},
          {"receive.denyCurrentBranch", "ignore"}
        ],
        do: git!(folder, ["config", key, value])

    program(root, "mise", """
    echo "$*" >> "#{root}/mise.log"
    [ ! -e "#{root}/mise.fails" ]
    """)

    # GitHub has no tests for a commit, and no release until this program makes one.
    program(root, "gh", """
    echo "$*" >> "#{root}/gh.log"
    case "$*" in
      "release view"*) [ -e "#{root}/released" ] ;;
      "release create"*) echo "$*" > "#{root}/released" ;;
    esac
    """)

    Application.put_env(:koba, :read_ticket, fn _, _, _ ->
      {:ok, %{title: "Search all links", body: "Add a search.", comments: []}}
    end)

    on_exit(fn -> Application.delete_env(:koba, :read_ticket) end)

    Repo.insert!(%Koba.Tasks.Catalog{
      repository: "example/repo",
      tasks: [%{"name" => "checks", "code" => "", "depends" => []}]
    })

    %{root: root, source: source, clone: clone}
  end

  defp program(root, name, text) do
    path = Path.join(root, "bin/#{name}")
    File.write!(path, "#!/bin/sh\n" <> text)
    File.chmod!(path, 0o755)
  end

  defp ticket(changes \\ %{}) do
    Map.merge(
      %{
        repository: "example/repo",
        number: 7,
        title: "Search",
        url: "https://example.test/7",
        work: [],
        parts: [],
        step: nil
      },
      changes
    )
  end

  defp start!(place, options \\ %{}) do
    {:ok, run} =
      Work.start(ticket(), Map.merge(%{"place" => place, "mode" => "steps"}, options))

    run
  end

  defp handoff!(root, step, changes) do
    handoff = Map.merge(%{result: "done", summary: "Step #{step} is good."}, changes)
    File.write!(Path.join(root, "handoff.#{step}"), Jason.encode!(handoff))
  end

  defp does!(root, step, text), do: File.write!(Path.join(root, "do.#{step}"), text)

  # A ticket that gives all its evidence.
  defp complete!(root) do
    handoff!(root, 3, %{
      criteria: [%{id: "K1-AC1", text: "It finds a link"}],
      files: ["docs/spec.md"]
    })

    does!(root, 3, "mkdir -p docs; echo spec > docs/spec.md")
    handoff!(root, 5, %{files: ["lib/link.ex", "test/link_test.exs", "CHANGELOG.md"]})
    does!(root, 7, "mkdir -p lib test; echo code > lib/link.ex; echo K1-AC1 > test/link_test.exs")

    handoff!(root, 7, %{
      summary: "Search finds all links.",
      files: ["lib/link.ex", "test/link_test.exs"],
      evidence: [%{criterion: "K1-AC1", test: "test/link_test.exs"}],
      decisions: [%{text: "Use one index", reason: "It is fast"}]
    })

    instructions!(root, %{".koba/steps/12.md" => "Program: koba:push-main"})
  end

  # The same ticket with a run that did steps 1 to 5. Only the first two tests need them all.
  defp middle!(root, place) do
    complete!(root)

    # The server has no tests, and nobody looks at the real system.
    for step <- [13, 14, 19, 20], do: :ok = Steps.save("example/repo", step, "Nothing", true)
    now = DateTime.utc_now(:second)

    run =
      Repo.insert!(%Work.Run{
        id: Ecto.UUID.generate(),
        repository: "example/repo",
        number: "7",
        title: "Search",
        place: place,
        mode: "steps",
        clone: Path.join(root, "workspace/repo"),
        folder: ".worktrees/GH-7-search",
        branch: "feat/GH-7-search",
        started_at: now,
        changed_at: now
      })

    for step <- [1, 2, 3, 5], reduce: [] do
      attempts ->
        file = Path.join(root, "handoff.#{step}")
        text = if File.exists?(file), do: File.read!(file), else: ~s({"summary": "Good."})
        handoff = Map.merge(%{"result" => "done", "decisions" => []}, Jason.decode!(text))
        fields = [state: "done", handoff: handoff, finished_at: now]
        {:ok, attempt} = Attempts.start(run, attempts, step, "claude", fields)
        attempts ++ [attempt]
    end

    run
  end

  defp launch!(run) do
    :ok = Server.launch(run)
    run
  end

  defp steps(run), do: for(a <- Attempts.list(run), do: {a.step, a.kind, a.state})
  # The last step is done, or something stopped the run.
  defp ended(run),
    do: wait_for(run.id, &(&1.finished_at != nil or (&1.state == "waits" and &1.step == 20)))

  defp waits(run), do: wait_for(run.id, &(&1.state == "waits"))
  defp main(source), do: git!(source, ~w(rev-parse main))

  test "K23-AC9 K23-AC8 K23-AC24 from step 1 to 20 without a question", context do
    %{root: root, source: source} = context
    complete!(root)

    instructions!(root, %{
      ".koba/steps/16.md" => "Program: koba:release\nMove the lines to the new version.",
      ".koba/steps/17.md" => "Program: echo deployed >> '#{root}/deploy.log'"
    })

    does!(root, 16, """
    printf '# Changelog\\n\\n## [Unreleased]\\n\\n## [1.1.0] - 2026-12-26\\n\\n- Search\\n' > CHANGELOG.md
    git add -A; git commit -q -m 'chore: release 1.1.0'
    """)

    handoff!(root, 16, %{files: ["CHANGELOG.md"]})
    run = start!("headless", %{"text" => "Be quick"}) |> ended()

    assert steps(run) == [
             {1, "program", "done"},
             {2, "claude", "done"},
             {3, "claude", "done"},
             {5, "claude", "done"},
             {6, "program", "done"},
             {7, "claude", "done"},
             {8, "program", "done"},
             {9, "program", "done"},
             {10, "claude", "done"},
             {12, "program", "done"},
             {13, "program", "done"},
             {14, "program", "done"},
             {16, "program", "handed_over"},
             {16, "claude", "done"},
             # The commit of the version needs its own checks, but no new review.
             {16, "program", "returned"},
             {9, "program", "done"},
             {12, "program", "done"},
             {13, "program", "done"},
             {14, "program", "done"},
             {16, "program", "done"},
             {17, "program", "done"},
             {19, "claude", "done"},
             {20, "program", "done"}
           ]

    assert {run.state, run.step} == {"waits", 20}
    assert Work.phase(run, []) == :done
    # The run stays the agent of the ticket, so the ticket shows "done".
    assert Work.of(Work.active(), run).id == run.id
    assert run.message =~ "# Report for #7"
    assert run.cost == 0.25 * 7
    assert Questions.all(run) == []
    assert git!(source, ~w(log -1 --format=%s main)) == "chore: release 1.1.0"
    assert git!(source, ~w(rev-parse v1.1.0)) == main(source)
    assert read(root, "released") =~ "release create v1.1.0"
    assert read(root, "deploy.log") == "deployed\n"

    valid = run |> Attempts.list() |> Attempts.valid()

    for {step, action} <- [
          {12, "koba:push-main"},
          {16, "koba:release"},
          {17, "echo deployed >> '#{root}/deploy.log'"}
        ] do
      assert %{"action" => ^action, "commit" => commit, "result" => "done"} = valid[step].proof
      assert commit == main(source)
      assert Enum.all?(valid[step].proof["conditions"], & &1["ok"])
    end

    assert valid[16].handoff["version"] == "1.1.0"
    assert [%Decision{text: "Use one index"}] = Repo.all(Decision)
    assert read(root, "prompt.2") =~ "ticket.md"
    assert read(root, "prompt.7") =~ "K1-AC1"
    refute File.exists?(Path.join(root, "rex.log"))
  end

  test "K23-AC1 K23-AC2 one session with one tab for each step", %{root: root} do
    complete!(root)
    run = start!("rex") |> ended()
    assert run.step == 20

    lines = root |> read("rex.log") |> String.split("\n")
    new = Enum.filter(lines, &(&1 =~ ~r/^new /))
    tabs = Enum.filter(lines, &(&1 =~ ~r/^window new /))
    assert [first] = new
    assert first =~ "new GH-7-search --window 01 Backlog --keep-open"

    names =
      for tab <- tabs,
          [_, name] <- [Regex.run(~r/-s session:1 (.*?) --focus=false/, tab)],
          do: name

    assert names == [
             "02 Triage",
             "03 Requirements and spec",
             "05 Plan",
             "06 Started",
             "07 Tests and code",
             "08 Committed on a branch",
             "09 Local checks",
             "10 Review",
             "12 Push to main",
             "13 On main",
             "14 Automated tests",
             "19 Acceptance on the real system",
             "20 Published and reported"
           ]

    blocks = for attempt <- Attempts.list(run), do: attempt.block
    assert length(Enum.uniq(blocks)) == 14
    # No tab of an earlier step closes.
    refute read(root, "rex.log") =~ "block close"
  end

  test "K23-AC2 two looks at the same end start one step", %{root: root} do
    run = middle!(root, "rex")
    File.write!(Path.join(root, "silent"), "")
    1..4 |> Enum.map(fn _ -> Task.async(fn -> Runner.go(run) end) end) |> Task.await_many()
    # The program of step 6 ends at once, and the session of step 7 says nothing.
    wait_for(run.id, &(&1.step == 7 and &1.block != nil))
    for _ <- 1..4, do: Server.news(run.id)
    assert Enum.drop(steps(run), 4) == [{6, "program", "done"}, {7, "claude", "starting"}]
    assert length(Regex.scan(~r/^(new|window new) /m, read(root, "rex.log"))) == 2
  end

  test "a session that closes gives a new one for the next tab", %{root: root} do
    run = middle!(root, "rex")
    File.write!(Path.join(root, "silent"), "")
    Work.update(run, session: "session:1")
    File.write!(Path.join(root, "nosession"), "")
    launch!(run)
    wait_for(run.id, &(&1.step == 7 and &1.block != nil))
    log = read(root, "rex.log")
    assert log =~ "window new -s session:1 06 Started --focus=false"
    assert log =~ "new GH-7-search --window 06 Started"
  end

  test "Koba asks one time for a handoff that is missing", %{root: root} do
    run = middle!(root, "headless")
    File.write!(Path.join(root, "mute"), "")
    launch!(run)
    waits(run)
    # Two sessions, and each one got a second request.
    assert Enum.drop(steps(run), 5) == [{7, "claude", "failed"}, {7, "claude", "failed"}]
    assert read(root, "claude.steps") == "7\n7\n7\n7\n"
    assert read(root, "prompt.7") =~ "Koba has no handoff of this step"

    assert [%{parts: %{"question" => "May Koba go on with step 7?"}} = question] =
             Questions.open(run)

    File.rm!(Path.join(root, "mute"))
    File.write!(Path.join(root, "forget"), "")
    assert :ok = Work.answer(question.id, "Go on")
    assert ended(run).state == "waits"
    assert Enum.count(steps(run), &(elem(&1, 0) == 7)) == 3
  end

  test "K23-AC6 K23-AC7 a program that fails gets three corrections, and then Koba asks",
       context do
    %{root: root} = context
    run = middle!(root, "headless")
    File.write!(Path.join(root, "mise.fails"), "")
    launch!(run)
    run = waits(run)

    fixes = Enum.filter(steps(run), &(elem(&1, 0) == 9))
    assert Enum.count(fixes, &(elem(&1, 1) == "fix")) == 3
    assert Enum.count(fixes, &(elem(&1, 1) == "program")) == 4
    assert read(root, "prompt.9") =~ "These checks failed: checks"
    attempts = Attempts.list(run)
    labels = for a <- attempts, a.step == 9, do: Attempts.label(attempts, a)

    assert Enum.take(labels, 3) == [
             "09 Local checks",
             "09 Local checks, fix 1",
             "09 Local checks (2)"
           ]

    assert [question] = Questions.open(run)
    assert question.parts["question"] == "May Koba go on with step 9?"
    assert Work.phase(run, [question]) == :decision

    # The yes starts the step again, and the limits count from there.
    File.rm!(Path.join(root, "mise.fails"))
    assert :ok = Work.answer(question.id, "Go on")
    assert {12, "program", "done"} = run |> ended() |> steps() |> List.last()
  end

  test "K23-AC45 a rule of the repository stops the push, and no session starts for it",
       context do
    run = middle!(context.root, "headless")
    instructions!(context.root, %{".nakama/delivery.json" => ~s({"mode":"collaborative"})})
    before = main(context.source)
    run = run |> launch!() |> waits()

    assert {12, "program", "failed"} = List.last(steps(run))
    refute Enum.any?(steps(run), &match?({12, "fix", _}, &1))
    assert main(context.source) == before
    assert [question] = Questions.open(run)
    assert question.parts["question"] =~ "A rule does not permit step 12"
    assert question.parts["why_now"] =~ "asks for a pull request with an approval"

    # Without a change of the rule, the same question comes again.
    assert :ok = Work.answer(question.id, "Go on")
    run = wait_for(run.id, &(&1.state == "waits" and Questions.open(&1) != []))
    assert Enum.count(steps(run), &match?({12, _, _}, &1)) == 2
  end

  test "K23-AC10 a missing criterion goes back to step 7, and then Koba asks", context do
    %{root: root, source: source} = context
    run = middle!(root, "headless")
    before = main(source)

    does!(
      root,
      7,
      "mkdir -p lib test; echo code > lib/link.ex; echo nothing > test/link_test.exs"
    )

    launch!(run)
    run = waits(run)

    assert read(root, "prompt.7") =~ "this is missing: No evidence for K1-AC1"
    assert Enum.count(steps(run), &(&1 == {12, "program", "returned"})) == 3
    assert main(source) == before
    assert [question] = Questions.open(run)
    assert Enum.map(question.parts["answers"], & &1["name"]) == ["Do it", "Try again", "Stop"]

    # K23-AC18: the yes is for this commit.
    assert :ok = Work.answer(question.id, "Do it")
    run = ended(run)
    proof = (run |> Attempts.list() |> Attempts.valid())[12].proof
    assert proof["owner"] and proof["commit"] == main(source)
    refute proof["commit"] == before
  end

  test "K23-AC12 K23-AC21 three reviews with findings, and then Koba asks", context do
    %{root: root, source: source} = context
    run = middle!(root, "headless")
    before = main(source)
    # The word "done" does not close a finding.
    handoff!(root, 10, %{findings: [%{text: "No limit", open: true}]})
    launch!(run)
    run = waits(run)
    assert Enum.count(steps(run), &(&1 == {10, "claude", "changes_needed"})) == 3
    assert Enum.count(steps(run), &(&1 == {11, "claude", "done"})) == 2
    assert read(root, "prompt.11") =~ "No limit"
    assert main(source) == before
    assert [question] = Questions.open(run)
    assert :ok = Work.answer(question.id, "Stop")
    assert Work.get(run.id).state == "stopped"
  end

  test "K23-AC17 a question stops only the step that needs its answer", %{root: root} do
    run = middle!(root, "headless")
    question = Map.merge(question(), %{"reason" => "product_choice", "needed_step" => 7})
    [_, _, third, fifth] = Attempts.list(run)
    for attempt <- [third, fifth], do: Questions.ask(run, attempt, [question])

    launch!(run)
    run = waits(run)
    assert List.last(steps(run)) == {6, "program", "done"}
    assert [%{questions: [first, second]}] = Map.values(Work.asking())

    assert :ok = Work.answer(first.id, "CSV")
    assert [%{questions: [%{id: id}]}] = Map.values(Work.asking())
    assert id == second.id
    assert :ok = Work.answer(second.id, "JSON")
    ended(run)
    assert read(root, "prompt.7") =~ "Which format does the export use? The owner: CSV"
  end

  test "a question of a handoff waits for the owner", %{root: root} do
    run = middle!(root, "headless")
    question = Map.merge(question(), %{"reason" => "product_choice", "needed_step" => 8})
    handoff!(root, 7, %{questions: [question]})
    launch!(run)
    run = waits(run)
    assert List.last(steps(run)) == {7, "claude", "done"}
    assert [%{reason: "product_choice", needed_step: 8, step: 7}] = Questions.open(run)
  end

  test "K23-AC22 the owner goes back, and later steps do not get the old handoffs", context do
    %{root: root} = context
    run = middle!(root, "headless") |> launch!() |> ended()
    count = length(steps(run))
    assert :ok = Work.say(run, "7", "Use the blue color")
    run = ended(run)
    attempts = Attempts.list(run)
    assert %{step: 7, attempt: 2, old: false} = Enum.at(attempts, count)
    assert attempts |> Enum.take(count) |> Enum.all?(&(&1.old == &1.step >= 7))
    assert read(root, "prompt.7") =~ "Use the blue color"
  end

  test "the owner stops a step and goes on", %{root: root} do
    run = middle!(root, "headless")
    File.write!(Path.join(root, "hold"), "")
    launch!(run)
    wait_until(fn -> File.exists?(Path.join(root, "claude.steps")) end)
    assert {:error, "The agent works now" <> _} = Work.say(Work.get(run.id), nil, "Hello")
    assert :ok = Work.stop(Work.get(run.id))
    run = Work.get(run.id)
    assert run.state == "stopped"
    assert List.last(steps(run)) == {7, "claude", "stopped"}

    File.rm!(Path.join(root, "hold"))
    assert :ok = Work.say(run, nil, "Be quick")
    ended(run)
    assert Enum.count(steps(run), &(elem(&1, 0) == 7)) == 2
    assert read(root, "prompt.7") =~ "Be quick"
  end

  test "K23-AC23 bad instructions stop the run with the name of the file", %{root: root} do
    run = middle!(root, "headless")
    instructions!(root, %{".koba/steps/07.md" => String.duplicate("a", 4_001)})
    run = run |> launch!() |> ended()
    assert run.state == "failed"
    assert run.message =~ ".koba/steps/07.md is too long"
    assert length(steps(run)) == 4
  end

  test "K23-AC25 a new start of Koba goes on with a headless step", %{root: root} do
    run = middle!(root, "headless")
    File.write!(Path.join(root, "hold"), "")
    launch!(run)
    wait_until(fn -> File.exists?(Path.join(root, "claude.steps")) end)

    # The same order as at the end of Koba. No query may be open, because it has the only connection.
    _ = :sys.get_state(Server)
    stop_supervised!(Server)
    stop_supervised!(Koba.Work.Programs)
    File.rm!(Path.join(root, "hold"))
    start_supervised!({Task.Supervisor, name: Koba.Work.Programs})
    start_supervised!({Server, tick: nil})
    ended(run)
    assert Enum.count(steps(run), &(elem(&1, 0) == 7)) == 1
    assert read(root, "prompt.7") =~ "Koba started again"
  end

  test "K23-AC25 a step on Rex that ended without Koba starts the next one", %{root: root} do
    run = middle!(root, "rex")
    File.write!(Path.join(root, "silent"), "")
    Work.update(run, session: "session:1", state: "working", step: 5)
    stop_supervised!(Server)
    start_supervised!({Server, tick: nil})
    for _ <- 1..3, do: look()
    wait_for(run.id, &(&1.step == 7 and &1.block != nil))
    assert Enum.drop(steps(run), 4) == [{6, "program", "done"}, {7, "claude", "starting"}]
  end

  test "K23-AC25 a tab that Koba opened but did not save", %{root: root} do
    run = middle!(root, "rex")
    Work.update(run, session: "session:1")
    {:ok, attempt} = Attempts.start(run, Attempts.list(run), 6, "program", state: "working")
    windows = [%{window_id: "w9", label: "06 Started", focused_block_id: "block:t9"}]
    File.write!(Path.join(root, "windows.json"), Jason.encode!(%{windows: windows}))
    Runner.resume(run)
    assert %{window: "w9", block: "block:t9"} = Repo.get(Attempt, attempt.id)
    assert Work.get(run.id).block == "block:t9"
    refute read(root, "rex.log") =~ "window new"
  end

  test "a closed tab stops the run, and an ended program fails its step", %{root: root} do
    run = middle!(root, "rex")
    File.write!(Path.join(root, "silent"), "")
    launch!(run)
    wait_for(run.id, &(&1.step == 7 and &1.block != nil))
    File.write!(Path.join(root, "closed"), "")
    run = look_for(run.id, &(&1.finished_at != nil))

    assert {run.state, run.message} ==
             {"ended", "The tab of step 7 is closed. Send a message to go on."}

    File.rm!(Path.join(root, "closed"))
    File.write!(Path.join(root, "ended"), "")
    assert :ok = Work.say(run, nil, "Go on")
    look_for(run.id, &(&1.state == "waits"))
    assert Enum.count(steps(run), &(&1 == {7, "claude", "failed"})) == 2
  end

  test "the owner stops a tab, and the other tabs stay", %{root: root} do
    run = middle!(root, "rex")
    File.write!(Path.join(root, "silent"), "")
    File.write!(Path.join(root, "other"), "")
    launch!(run)
    run = wait_for(run.id, &(&1.step == 7 and &1.block != nil))
    assert :ok = Work.stop(run)
    assert List.last(steps(run)) == {7, "claude", "stopped"}
    log = read(root, "rex.log")
    assert Regex.scan(~r/^block close .*$/m, log) == [["block close -s session:1 #{run.block}"]]
    refute log =~ ~r/^kill/m
  end

  test "an error of Rex stops the run with its text", %{root: root} do
    run = middle!(root, "rex")
    File.write!(Path.join(root, "refuse"), "")
    run = run |> launch!() |> ended()
    assert {run.state, run.message} == {"failed", "Error: no Rex server"}
    assert List.last(steps(run)) == {6, "program", "failed"}
  end

  test "K17-AC8 the question about the trust shows in the page", %{root: root} do
    run = middle!(root, "rex")
    File.write!(Path.join(root, "silent"), "")
    launch!(run)
    run = look_for(run.id, &(&1.state == "asks"))
    assert run.step == 7
    assert run.block == Repo.get_by!(Attempt, run_id: run.id, step: 7).block
  end

  test "the owner tests what no program can test", %{root: root} do
    run = middle!(root, "headless")
    third = run |> Attempts.list() |> Enum.at(2)
    by_owner = %{"id" => "K1-AC2", "text" => "It looks good", "owner" => true}
    criteria = third.handoff["criteria"] ++ [by_owner]
    Attempts.update(third, handoff: %{third.handoff | "criteria" => criteria})

    launch!(run)
    run = waits(run)
    assert List.last(steps(run)) == {15, "owner", "waits"}
    assert [question] = Questions.open(run)
    assert [%{"text" => "K1-AC2: It looks good"}] = question.parts["facts"]
    assert :ok = Work.answer(question.id, "Yes")
    assert run |> ended() |> steps() |> List.last() == {15, "owner", "done"}
  end

  test "Rex says if only the program ended", %{root: root} do
    run = %{session: "session:1", block: "block:1", server: nil}
    assert Rex.state(run) == :yes
    File.write!(Path.join(root, "ended"), "")
    assert {Rex.state(run), Rex.alive?(run)} == {:ended, :no}
    File.write!(Path.join(root, "closed"), "")
    assert {Rex.state(run), Rex.alive?(run)} == {:gone, :no}
  end
end
