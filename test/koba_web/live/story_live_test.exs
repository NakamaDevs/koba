defmodule KobaWeb.StoryLiveTest do
  @moduledoc "The page of a run with steps. See `docs/specs/k23-steps-to-the-end.md`."
  use KobaWeb.ConnCase, async: false

  import Koba.AgentFixture
  import Phoenix.LiveViewTest

  alias Koba.{Observer, Repo, Work}
  alias Koba.Tickets.Issue
  alias Koba.Work.{Attempts, Decision, Questions, Run}

  @page "/tickets/example/repo/1"
  @now ~U[2026-12-26 10:00:00Z]

  setup %{conn: conn} do
    start_supervised!(Koba.Jido)
    agents!()

    issue = %Issue{
      number: 1,
      title: "Synthetic",
      url: "https://example.test/issues/1",
      created_at: ~U[2026-12-14 08:00:00Z],
      board_status: "Todo",
      comments: []
    }

    :ok = Observer.observe("example/repo", fn _ -> {:ok, %{issues: [issue], tags: []}} end)
    %{conn: %{conn | host: "localhost"}}
  end

  # `tries` has the step, the kind, the state, and other fields of each attempt.
  defp run!(fields, tries) do
    run =
      Repo.insert!(
        struct!(
          %Run{
            id: Ecto.UUID.generate(),
            repository: "example/repo",
            number: "1",
            title: "Synthetic",
            place: "headless",
            mode: "steps",
            clone: "repo",
            folder: ".worktrees/GH-1-synthetic",
            branch: "feat/GH-1-synthetic",
            state: "working",
            started_at: @now,
            changed_at: @now
          },
          fields
        )
      )

    for {step, kind, state, more} <- tries, reduce: [] do
      attempts ->
        {:ok, attempt} = Attempts.start(run, attempts, step, kind, [state: state] ++ more)
        attempts ++ [attempt]
    end

    run
  end

  defp said(text, more \\ %{}),
    do: [handoff: Map.merge(%{"result" => "done", "summary" => text}, more)]

  defp decide!(run, step, texts) do
    attempt = Enum.find(Attempts.list(run), &(&1.step == step))

    for text <- texts do
      Repo.insert!(%Decision{
        run_id: run.id,
        attempt_id: attempt.id,
        text: text,
        reason: "Because of #{text}",
        options: ["Another way"]
      })
    end
  end

  defp ask!(run, step, questions) do
    attempt = Enum.find(Attempts.list(run), &(&1.step == step))

    questions =
      for changes <- questions,
          do: question() |> Map.merge(%{"reason" => "product_choice"}) |> Map.merge(changes)

    Questions.ask(run, attempt, questions)
  end

  defp open(conn) do
    {:ok, view, _} = live(conn, @page)
    view
  end

  test "K23-AC29 which step works, and what each step decided", %{conn: conn} do
    run =
      run!(%{step: 7}, [
        {1, "program", "done", said("The ticket has a text.")},
        {3, "claude", "done", said("Two criteria.")},
        {5, "claude", "done", said("Three small changes.")},
        {7, "claude", "working", []}
      ])

    decide!(run, 3, ["Use CSV", "One page", "No login", "Keep the old address"])
    view = open(conn)

    assert has_element?(view, "#agent-state [data-phase=works]")
    assert has_element?(view, "#agent-state", "You have nothing to do.")
    assert has_element?(view, "#current-step [data-agent-step='7']", "Tests and code")
    assert has_element?(view, "#current-step", "Claude does this step")
    assert has_element?(view, "#run-step-7[aria-current=step][data-step-state=working]")

    assert has_element?(view, "#run-step-3 [data-summary]", "Two criteria.")
    assert has_element?(view, "#run-step-3 [data-decisions]", "Use CSV")
    refute has_element?(view, "#run-step-3 [data-decisions]", "Keep the old address")
    assert has_element?(view, "#run-step-3-more summary", "1 more")
    assert has_element?(view, "#run-step-3-more", "Because of Keep the old address")

    assert has_element?(view, "#run-step-4[data-step-state=not_needed]")
    assert has_element?(view, "#later-steps", "8. Committed on a branch")
    # The other list of the steps would say the same a second time.
    refute has_element?(view, "#steps")
    refute has_element?(view, "#decision")
  end

  test "K23-AC54 the page shows what the session does now", %{conn: conn} do
    events =
      for {event, more} <- [
            {"UserPromptSubmit", %{"text" => "Do the step"}},
            {"say", %{"text" => "I read the spec."}},
            {"PreToolUse", %{"tool" => "Bash", "text" => "Run the tests"}},
            {"retry", %{"text" => "Claude does not answer (server_error). Try 1 of 10."}}
          ],
          do: Map.merge(%{"event" => event, "at" => 1_798_279_200}, more)

    run = run!(%{step: 7, events: events}, [{7, "claude", "working", []}])
    view = open(conn)
    assert has_element?(view, "#live-events li:first-child", "Try 1 of 10.")
    assert has_element?(view, "#live-events li", "Run the tests")
    assert has_element?(view, "#live-events li", "I read the spec.")
    refute has_element?(view, "#live-events li", "Do the step")

    result = %{"event" => "result", "at" => 1_798_279_300, "text" => "All good."}
    Work.update(run, events: events ++ [result])
    assert has_element?(view, "#live-events li:first-child", "Result")
  end

  test "K23-AC30 a question that does not stop the work yet", %{conn: conn} do
    run =
      run!(%{step: 5}, [{3, "claude", "done", said("Good.")}, {5, "claude", "working", []}])

    ask!(run, 3, [%{"needed_step" => 7}])
    view = open(conn)

    assert has_element?(view, "#decision-title", "Koba has a question")
    assert has_element?(view, "#decision-until", "before step 7")
    assert has_element?(view, "#agent-state [data-phase=works]")
    assert has_element?(view, "#agent-state", "until step 7")
    # Nothing waits for the owner now, so the lists do not say it.
    assert Work.asking() == %{}

    [question] = Questions.open(run)
    view |> element("#question-#{question.id}-1") |> render_click()
    refute has_element?(view, "#decision")
    assert has_element?(view, "#run-step-4[data-step-state=answered]", "You: CSV")
  end

  test "K23-AC31 one button gives all recommended answers", %{conn: conn} do
    run =
      run!(%{step: 6, state: "waits"}, [
        {3, "claude", "done", said("Good.")},
        {6, "program", "done", said("Good.")}
      ])

    ask!(run, 3, [%{"needed_step" => 7}, %{"question" => "Which name?", "needed_step" => 7}])
    view = open(conn)

    assert has_element?(view, "#decision-title", "Your decision is needed")
    refute has_element?(view, "#agent-state")
    refute has_element?(view, "#decision-count")
    assert has_element?(view, "#current-step", "waits for your answer before step 7")

    # An answer to one question leaves the other one.
    [first, second] = Questions.open(run)
    view |> element("#question-#{first.id}-2") |> render_click()
    assert_push_event(view, "focus-on", %{id: "decision"})
    refute has_element?(view, "#question-#{first.id}")
    assert has_element?(view, "#question-#{second.id}")
    refute has_element?(view, "#accept-all")
    assert Repo.reload(first).answer == "JSON"
  end

  test "K23-AC31 all recommended answers at once", %{conn: conn} do
    # No process goes on after the answers, because the run ended.
    run =
      run!(%{step: 6, state: "failed", message: "It broke", finished_at: @now}, [
        {3, "claude", "done", said("Good.")},
        {6, "program", "failed", []}
      ])

    ask!(run, 3, [%{"needed_step" => 7}, %{"question" => "Which name?", "needed_step" => 7}])
    view = open(conn)
    view |> element("#accept-all") |> render_click()
    assert_push_event(view, "focus-on", %{id: "agent-state"})
    refute has_element?(view, "#decision")
    assert Questions.open(run) == []
    assert Enum.map(Questions.all(run), & &1.answer) == ["CSV", "CSV"]
    assert has_element?(view, "#agent-error", "It broke")
    assert has_element?(view, "#go-on", "Go on")
    # Git shows only step 1, and a second list with it would be confusing.
    refute has_element?(view, "#steps")
  end

  test "K23-AC32 the proof, the tries, and a step that waits for another person", %{conn: conn} do
    conditions = [
      %{"name" => "criteria", "ok" => true},
      %{"name" => "review", "ok" => false, "text" => "An open finding: slow"}
    ]

    proof = %{"commit" => "abcdef0123456", "conditions" => conditions, "owner" => false}
    good = %{proof | "conditions" => [hd(conditions)]}

    run!(%{step: 12, message: "The pull request needs an approval."}, [
      {9, "program", "failed", [message: "A test failed"]},
      {9, "fix", "done", said("Corrected the test.")},
      {9, "program", "done", said("All checks passed.")},
      {12, "program", "returned", [proof: proof, message: "An open finding"]},
      {12, "program", "waits", [proof: good, message: "The pull request needs an approval."]}
    ])

    view = open(conn)
    assert has_element?(view, "#current-step", "waits for another person")
    assert has_element?(view, "#agent [data-agent-message]", "needs an approval")
    assert has_element?(view, "#run-step-12 [data-proof]", "abcdef0")
    assert has_element?(view, "#run-step-12 [data-proof]", "all 1 conditions are true")
    refute has_element?(view, "#run-step-12 [data-proof]", "truefalse")
    assert has_element?(view, "#run-step-12-more", "12 Push to main: sent back")
    assert has_element?(view, "#run-step-9-more", "09 Local checks, fix 1: corrected")
    assert has_element?(view, "#earlier-steps", "1. Backlog")
  end

  test "K23-AC33 all steps are done, also in the lists", %{conn: conn} do
    report = "# Report\n\nAll is **good**."

    run =
      run!(%{step: 20, state: "waits", message: report}, [
        {1, "program", "done", said("Good.")},
        {20, "program", "done", said("The report is ready.") ++ [message: report]}
      ])

    view = open(conn)
    assert has_element?(view, "#agent-state [data-phase=done]")
    assert has_element?(view, "#agent [data-agent-message] strong", "good")
    refute has_element?(view, "#current-step")
    refute has_element?(view, "#later-steps")
    refute has_element?(view, "#go-on")
    assert has_element?(view, "[data-state-badge]", "done")

    {:ok, home, _} = live(conn, "/tickets")
    assert has_element?(home, "#ticket-example-repo-1 [data-state-badge]", "done")
    assert Work.get(run.id).finished_at == nil
  end

  test "K23-AC46 the page says that Rex does not answer", %{conn: conn} do
    long = DateTime.add(DateTime.utc_now(:second), -301)

    run =
      run!(%{step: 7, place: "rex"}, [{7, "claude", "working", [unanswered_at: long]}])

    view = open(conn)
    assert has_element?(view, "#rex-silent", "Rex does not answer")
    [attempt] = Attempts.list(run)
    Attempts.update(attempt, unanswered_at: DateTime.add(long, 60))
    Work.broadcast()
    refute has_element?(view, "#rex-silent")
  end

  test "K23-AC48 the page says that the repository has no checks", %{conn: conn} do
    run = run!(%{step: 3, unchecked: true}, [{3, "claude", "working", []}])
    view = open(conn)
    assert has_element?(view, "#no-checks", "step 12")
    Work.update(run, step: 12)
    refute has_element?(view, "#no-checks")
  end

  test "K23-AC34 the step of Koba counts when it goes back", %{conn: conn} do
    run!(%{step: 3}, [
      {12, "program", "returned", []},
      {3, "claude", "working", []}
    ])

    view = open(conn)
    assert has_element?(view, "#current-step [data-agent-step='3']")
    {:ok, list, _} = live(conn, "/tickets")
    assert has_element?(list, "#ticket-example-repo-1 [data-step='3']")
  end

  test "K23-AC35 a question of Koba itself, and no answer from another device", %{conn: conn} do
    run = run!(%{step: 12, state: "waits"}, [{12, "program", "returned", []}])
    [attempt] = Attempts.list(run)
    facts = [%{"text" => "No evidence for K1-AC1", "url" => "/tickets/example/repo/1"}]
    Questions.ask_koba(run, attempt, "evidence", 12, %{question() | "facts" => facts})

    view = open(conn)
    [question] = Questions.open(run)
    assert has_element?(view, "#question-#{question.id}-context li", "No evidence for K1-AC1")
    # The address is this page, so it is not a link without a name.
    refute has_element?(view, "#question-#{question.id}-context a")

    view = open(%{conn | host: "100.64.0.1"})
    assert has_element?(view, "#decision", "Koba does not know you")
    for id <- ~w(accept-all go-on), do: refute(has_element?(view, "##{id}"))
    render_click(view, "work-accept", %{"id" => run.id})
    assert [%{state: "open"}] = Questions.open(run)
  end
end
