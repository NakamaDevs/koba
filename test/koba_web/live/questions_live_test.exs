defmodule KobaWeb.QuestionsLiveTest do
  use KobaWeb.ConnCase, async: false

  import Koba.AgentFixture
  import Phoenix.LiveViewTest

  alias Koba.{Observer, Work}
  alias Koba.Tickets.Issue

  @page "/tickets/example/repo/1"

  setup %{conn: conn} do
    start_supervised!(Koba.Jido)
    root = agents!()

    issue = %Issue{
      number: 1,
      title: "Synthetic",
      url: "https://example.test/issues/1",
      created_at: ~U[2026-12-14 08:00:00Z],
      board_status: "Todo",
      comments: []
    }

    :ok = Observer.observe("example/repo", fn _ -> {:ok, %{issues: [issue], tags: []}} end)
    %{conn: %{conn | host: "localhost"}, root: root}
  end

  defp asked(root, questions \\ [%{}], place \\ "headless") do
    if questions != [], do: ask!(root, questions)
    {:ok, ticket} = Koba.Board.ticket("example/repo", 1)
    {:ok, run} = Work.start(ticket, %{"place" => place})

    if place == "rex" do
      wait_for(run.id, & &1.session)
      look_for(run.id, &(&1.state in ~w(waits asks)))
    else
      wait_for(run.id, &(&1.cost > 0))
    end
  end

  defp texts(view, selector),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(selector)
      |> Enum.map(&text/1)

  defp text(node), do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  test "K21-AC4 the callout has the question, the answers, and the context", %{
    conn: conn,
    root: root
  } do
    facts = [
      %{"text" => "The users import CSV files.", "url" => "https://example.test/import"},
      %{"text" => "The page is new.", "file" => "new.md"}
    ]

    run = asked(root)
    [question] = Work.Questions.open(run)
    commit = String.duplicate("a", 40)
    facts = facts ++ [%{"text" => "Old", "file" => "docs/a b.md", "commit" => commit}]

    question
    |> Ecto.Changeset.change(parts: Map.put(question.parts, "facts", facts))
    |> Koba.Repo.update!()

    {:ok, view, _} = live(conn, @page)
    assert has_element?(view, "#decision[role=region][aria-labelledby=decision-title]")
    assert has_element?(view, "#decision-title", "Your decision is needed")
    assert has_element?(view, "#decision h4", "Which format does the export use?")
    assert has_element?(view, "#decision", "The tests need one format")
    # The parts that do not help to decide are in the context.
    context = "#question-#{question.id}-context"
    assert has_element?(view, context, "The code of the export.")
    assert has_element?(view, context, "The agent finishes the page.")

    assert [
             "CSV Recommended Opens in each spreadsheet. You cannot undo this. " <>
               "Why: The users already have CSV files.",
             "JSON Keeps the types."
           ] = texts(view, "#decision [data-answer] button")

    # The whole answer is the button. A screen reader says its name, and then its result.
    for index <- 1..2 do
      id = "question-#{question.id}-#{index}"

      assert has_element?(
               view,
               "button##{id}[aria-labelledby='#{id}-name'][aria-describedby='#{id}-result']"
             )

      assert has_element?(view, "##{id} ##{id}-name")
      assert has_element?(view, "##{id} ##{id}-result")
    end

    assert has_element?(view, "#decision a[href='https://example.test/import']", "example.test")

    link = "https://github.com/example/repo/blob/#{commit}/docs/a%20b.md"
    assert has_element?(view, "#decision a[href='#{link}']", "docs/a b.md")
    assert has_element?(view, "#decision li", "new.md, only in the worktree")

    # The page says one time that it needs a decision, and the rest of it steps back.
    assert [_] = texts(view, "[data-phase=decision], #decision-title")
    assert has_element?(view, "#agent details#agent-message", "Which color?")
    assert has_element?(view, "#agent details", "More actions")
    refute has_element?(view, "[role=alert] button[phx-click=work-answer]")
  end

  test "K21-AC6 one click, and a line with the answer", %{conn: conn, root: root} do
    run = asked(root)
    {:ok, view, _} = live(conn, @page)
    view |> element("#decision button", "CSV") |> render_click()
    assert_push_event(view, "focus-on", %{id: "agent-state"})
    refute has_element?(view, "#decision")

    line = "#last-answers [data-closed-by=answer]"
    assert has_element?(view, line, "Which format does the export use?")
    assert has_element?(view, line, "CSV")
    [text] = texts(view, line)
    assert text =~ ~r/CSV\s?, \d\d:\d\d$/

    wait_for(run.id, &(&1.cost == 0.5))
    assert read(root, "claude.prompt") =~ "Answer: CSV"
  end

  test "K21-AC7 a selected answer waits for the other one", %{conn: conn, root: root} do
    asked(root, [%{}, %{"question" => "Is the old export still necessary?"}])
    {:ok, view, _} = live(conn, @page)
    [first, second] = Work.Questions.of_ticket("example/repo", 1) |> Enum.sort_by(& &1.position)
    assert has_element?(view, "#decision-count", "0 of 2")

    view |> element("#question-#{first.id} button", "JSON") |> render_click()
    assert has_element?(view, "#question-#{first.id} button[aria-pressed=true]", "JSON")
    assert has_element?(view, "#question-#{first.id} button[aria-pressed=false]", "CSV")
    assert has_element?(view, "#decision-count", "1 of 2")

    view |> form("#question-#{first.id}-form", answer: "Both of them") |> render_submit()
    assert has_element?(view, "#question-#{first.id} [data-own-answer]", "Both of them")
    refute has_element?(view, "#question-#{first.id} button[aria-pressed=true]")

    view |> element("#question-#{second.id} button", "CSV") |> render_click()
    refute has_element?(view, "#decision")
    assert [_, _] = texts(view, "#last-answers li")
  end

  test "K21-AC8 other words of the owner", %{conn: conn, root: root} do
    run = asked(root)
    [question] = Work.Questions.open(run)
    {:ok, view, _} = live(conn, @page)
    form = "#question-#{question.id}-form"

    view |> form(form, answer: "  ") |> render_submit()
    assert has_element?(view, "#flash-error", "Write an answer")
    # The browser owns the text, so a change of the run does not remove it.
    assert has_element?(view, "#{form} [phx-update=ignore] textarea")

    view |> form(form, answer: "Use XML") |> render_submit()
    wait_for(run.id, &(&1.cost == 0.5))
    assert read(root, "claude.prompt") =~ "Answer (the words of the owner): Use XML"
  end

  test "K21-AC9 K21-AC10 a second click, and an answer that does not arrive", %{
    conn: conn,
    root: root
  } do
    run = asked(root, [%{}], "rex")
    [question] = Work.Questions.open(run)
    {:ok, view, _} = live(conn, @page)

    File.write!(Path.join(root, "deaf"), "")
    view |> element("#decision button", "CSV") |> render_click()
    assert has_element?(view, "#flash-error", "the server does not answer")
    assert has_element?(view, "#decision button", "CSV")
    File.rm!(Path.join(root, "deaf"))

    view |> element("#decision button", "CSV") |> render_click()
    refute has_element?(view, "#decision")
    refute has_element?(view, "#flash-error")
    sent = read(root, "rex.log")

    # Another page still had the button.
    render_click(view, "work-answer", %{"question" => "#{question.id}", "answer" => "JSON"})
    assert has_element?(view, "#flash-error", "already has an answer: CSV")
    assert read(root, "rex.log") == sent
    render_click(view, "work-answer", %{"question" => "x", "answer" => "JSON"})
    assert has_element?(view, "#flash-error", "does not know this question")
  end

  test "K21-AC12 a message without the parts has no callout", %{conn: conn, root: root} do
    asked(root, [])
    {:ok, view, _} = live(conn, @page)
    refute has_element?(view, "#decision")
    assert has_element?(view, "#agent-message-title", "Message of the agent")
    assert has_element?(view, "#agent [data-agent-message]", "Which color?")
  end

  test "K21-AC13 K23-AC28 each state has its icon, name, and sentence", %{conn: conn, root: root} do
    run = asked(root, [])
    {:ok, view, _} = live(conn, @page)

    for {state, step, phase, icon, name, sentence, title} <- [
          {"starting", 7, "works", "loader-circle", "works", "You have nothing to do.", nil},
          {"working", 7, "works", "loader-circle", "works", "The agent works.", nil},
          {"asks", 7, "decision", "circle-question-mark", "your decision", "Your decision", nil},
          {"waits", 15, "test", "flask-conical", "your test", "Do the test", "Test for you"},
          {"waits", 7, "message", "message-circle", "finished its turn", "Nothing is necessary.",
           "Message of the agent"},
          {"waits", 20, "done", "circle-check", "done", "Read its report.",
           "Report of the agent"},
          {"failed", 7, "failed", "circle-x", "error", "Send a message to try again.", nil},
          {"stopped", 7, "stopped", "circle-stop", "stopped", "You stopped the agent.", nil},
          {"interrupted", 7, "interrupted", "unplug", "interrupted", "Koba started again", nil},
          {"ended", 7, "ended", "circle-minus", "ended", "The session of the agent closed.", nil}
        ] do
      Work.update(Work.get(run.id), state: state, step: step)
      # The callout says it, and the card of the agent does not repeat it.
      state = if phase == "decision", do: "#decision", else: "#agent-state[role=status]"
      assert has_element?(view, "#agent-state") == (phase != "decision")

      if phase != "decision",
        do: assert(has_element?(view, "#{state} [data-phase=#{phase}]", name))

      refute has_element?(view, "[data-phase]", "your turn")
      assert has_element?(view, "#{state} .lucide-#{icon}")
      assert has_element?(view, state, sentence)
      if title, do: assert(has_element?(view, "#agent-message-title", title))
      assert has_element?(view, "#agent [role=alert]") == (phase == "failed")
      assert has_element?(view, "#decision") == (phase == "decision")
    end
  end

  test "K21-AC14 K21-AC3 the lists have the question in one line, until it has an answer", %{
    conn: conn,
    root: root
  } do
    run = asked(root, [%{}, %{"question" => "Is the old export still necessary?"}])
    # This ticket is not in "Waiting for you", and nobody started it.
    pages = [
      {~p"/", "#agent-questions"},
      {~p"/tickets", "#ticket-example-repo-1"},
      {~p"/agents", "[data-run='#{run.id}']"}
    ]

    views =
      for {path, place} <- pages do
        {:ok, view, _} = live(conn, path)
        line = "#{place} a[data-question-line][href='#{@page}']"
        assert has_element?(view, line, "Which format does the export use?")
        assert has_element?(view, line, "and 1 more")
        refute has_element?(view, place, "Which color?")
        {view, line}
      end

    assert :ok = Work.stop(run)
    for {view, line} <- views, do: refute(has_element?(view, line))
    {:ok, view, _} = live(conn, ~p"/")
    refute has_element?(view, "#agent-questions")
  end

  test "K21-AC14 a question of the terminal is also in the lists", %{conn: conn, root: root} do
    File.write!(Path.join(root, "silent"), "")
    asked(root, [], "rex")
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#agent-questions a[data-question-line]", "The terminal asks")
    {:ok, view, _} = live(conn, @page)
    assert has_element?(view, "#decision", "The question is in the terminal")
    refute has_element?(view, "#agent button", "Show the terminal")
  end

  test "K21-AC15 a device without a person reads the question, and cannot answer", %{
    conn: conn,
    root: root
  } do
    run = asked(root)
    [question] = Work.Questions.open(run)

    {:ok, view, _} =
      %{conn | host: "mac.example.ts.net"}
      |> put_req_header("x-forwarded-for", "100.64.0.9")
      |> live(@page)

    assert has_element?(view, "#decision [data-answer=CSV]", "Opens in each spreadsheet.")
    refute has_element?(view, "#decision button")
    refute has_element?(view, "#decision form")

    render_click(view, "work-answer", %{"question" => "#{question.id}", "answer" => "CSV"})
    assert has_element?(view, "#flash-error", "Koba does not know you")
    assert Work.Questions.get(question.id).state == "open"
  end
end
