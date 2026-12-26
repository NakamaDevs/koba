defmodule KobaWeb.AgentsLiveTest do
  use KobaWeb.ConnCase, async: false

  import Koba.AgentFixture
  import Phoenix.LiveViewTest

  alias Koba.{Observer, Work}
  alias Koba.Tickets.Issue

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

  test "K17-AC1 K17-AC3 K17-AC4 start from a list, and help on the ticket", %{
    conn: conn,
    root: root
  } do
    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    view |> element("#ticket-example-repo-1 button", "Start") |> render_click()
    assert has_element?(view, "#start-work", "Synthetic")

    # Only a program of Koba pushes, so the form does not have "May push".
    assert has_element?(view, "#start-work-form option[value='1'][selected]")
    refute has_element?(view, "#start-work-form [name='start[may_push]']")
    File.write!(Path.join(root, "hold"), "")

    {:error, {:live_redirect, %{to: to}}} =
      view |> form("#start-work-form", start: %{place: "headless", step: "3"}) |> render_submit()

    assert to == "/tickets/example/repo/1"
    [run] = Work.runs("example/repo", 1)
    assert run.mode == "steps"
    wait_until(fn -> File.exists?(Path.join(root, "claude.steps")) end)

    {:ok, view, _} = live(conn, to)
    assert has_element?(view, "#agent [data-agent-step='3']", "Requirements and spec")
    assert has_element?(view, "#run-step-3[data-step-state=working]", "works now")
    refute has_element?(view, "#agent button", "May push")
    view |> element("#agent button", "Stop the agent") |> render_click()
    assert has_element?(view, "#agent [data-work-state=stopped]")
  end

  test "K23-AC48 the form says that the repository has no checks", %{conn: conn, root: root} do
    open = fn ->
      {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
      view |> element("#ticket-example-repo-1 button", "Start") |> render_click()
      view
    end

    assert has_element?(open.(), "#start-no-checks", "step 12")
    instructions!(root, %{".koba/steps/09.md" => "Program: make test"})
    refute has_element?(open.(), "#start-no-checks")
  end

  test "K23-AC26 an agent from before the steps keeps its page", %{conn: conn, root: root} do
    {:ok, ticket} = Koba.Board.ticket("example/repo", 1)
    {:ok, run} = Work.start(ticket, %{"place" => "headless", "step" => "3"})
    wait_for(run.id, &(&1.state == "waits"))

    {:ok, view, _} = live(conn, ~p"/tickets/example/repo/1")
    assert has_element?(view, "#agent button", "May push")
    assert has_element?(view, "#agent [data-work-state=waits]", "finished its turn")
    assert has_element?(view, "#agent [data-agent-step='7']", "Tests and code")
    assert has_element?(view, "#agent [data-agent-message]", "Which color?")

    # Git and the board still say step 1.
    assert has_element?(view, "#steps [aria-current=step]", "7. Tests and code")
    {:ok, list, _} = live(conn, ~p"/tickets")
    assert has_element?(list, "#ticket-example-repo-1 [data-step='7']")

    assert has_element?(
             list,
             "#ticket-example-repo-1 [data-column=agent] [data-work-state=waits]"
           )

    refute has_element?(list, "#ticket-example-repo-1 button", "Start")

    view |> form("#say-#{run.id}", text: "Blue", step: "8") |> render_submit()
    wait_for(run.id, &(&1.cost == 0.5))
    assert read(root, "claude.prompt") =~ "Go to step 8"

    view |> element("#agent button", "Stop the agent") |> render_click()
    assert has_element?(view, "#agent [data-work-state=stopped]")
  end

  test "K17-AC2 K17-AC5 the default place, and the terminal", %{conn: conn, root: root} do
    {:ok, view, _} = live(conn, ~p"/agents")
    _ = :sys.get_state(view.pid)
    wait_until(fn -> has_element?(view, "[data-server=mini]") end)

    view
    |> form("#places-form",
      setting: %{place: "rex", server: "mini", folders: %{"mini" => root <> "/workspace"}}
    )
    |> render_submit()

    assert %{place: "rex", server: "mini"} = Work.setting()

    {:ok, view, _} = live(conn, ~p"/tickets/example/repo/1")
    view |> element("button", "Start") |> render_click()
    assert has_element?(view, "#start-work-form input[value=rex][checked]")
    assert has_element?(view, "#start-work-form option[value=mini][selected]")
    File.write!(Path.join(root, "nosession"), "")
    view |> form("#start-work-form", start: %{step: "2"}) |> render_submit()

    [run] = Work.runs("example/repo", 1)
    wait_for(run.id, & &1.block)
    {:ok, view, _} = live(conn, ~p"/tickets/example/repo/1")
    view |> element("#agent button", "Show the terminal") |> render_click()
    wait_until(fn -> has_element?(view, "[data-screen]", "1. Yes") end)
    # The session of a step takes no keys, but an agent with one conversation does.
    refute has_element?(view, "#agent button[phx-value-key]")
    Work.update(Work.get(run.id), mode: "single")
    wait_until(fn -> has_element?(view, "#agent button[phx-value-key='1']") end)
    view |> element("#agent button[phx-value-key='1']") |> render_click()
    assert read(root, "rex.log") =~ "-S mini send-key -s session:1 -b block:1 1\n"
  end

  test "K20-AC1 the page says that the default place is also for plans and reports", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/agents")
    assert has_element?(view, "#places", "also for plans and for the reports of reviews")
    assert has_element?(view, "#places", "always on this computer")
  end

  test "K17-AC9 only the owner says that a repository has trust", %{conn: conn, root: root} do
    File.write!(Path.join(root, "silent"), "")
    File.write!(Path.join(root, "trust"), "")
    {:ok, ticket} = Koba.Board.ticket("example/repo", 1)
    {:ok, run} = Work.start(ticket, %{"place" => "rex"})
    wait_for(run.id, & &1.session)
    look_for(run.id, &(&1.state == "asks"))

    # The question is on the page without a click, and Koba sent no key.
    {:ok, view, _} = live(conn, ~p"/tickets/example/repo/1")
    wait_until(fn -> has_element?(view, "#decision button", "Yes, I trust this repository") end)
    refute read(root, "rex.log") =~ "send-key"

    view |> element("#decision button", "Yes, I trust this repository") |> render_click()
    assert read(root, "rex.log") =~ "block:1 down"
    assert read(root, "rex.log") =~ "block:1 enter"
  end

  test "K21-AC1 K21-AC2 the message is formatted, and the lists have it in one line", %{
    conn: conn
  } do
    {:ok, ticket} = Koba.Board.ticket("example/repo", 1)
    {:ok, run} = Work.start(ticket, %{"place" => "headless"})
    run = wait_for(run.id, &(&1.cost == 0.25))
    Work.update(run, message: "**Bold** <script>alert(1)</script>\n\n- `one`")

    {:ok, view, _} = live(conn, ~p"/tickets/example/repo/1")
    assert has_element?(view, "[data-agent-message] strong", "Bold")
    assert has_element?(view, "[data-agent-message] li code", "one")
    refute has_element?(view, "[data-agent-message] script")
    refute has_element?(view, "[data-agent-message].whitespace-pre-wrap")

    {:ok, view, _} = live(conn, ~p"/agents")
    assert has_element?(view, "[data-run] p", "Bold <script>alert(1)</script> one")
  end

  test "K17-AC6 the owner changes a step", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/steps?repo=example/repo")
    view |> form("#step-example-repo-7 form", text: "Test first") |> render_submit()
    assert has_element?(view, "#step-example-repo-7", "yours, for this repository")
    assert Work.Steps.get("example/repo", 7).instructions == "Test first"
    view |> element("#step-example-repo-7 button", "Remove my text") |> render_click()
    assert has_element?(view, "#step-example-repo-7", "text of Koba")
  end

  test "K19-AC10 each step shows its base text and its files", %{conn: conn, root: root} do
    :ok = Work.Steps.save("example/repo", 7, "Test in the evening", false)

    instructions!(root, %{
      ".koba/steps/07.md" => "Test first",
      ".koba/steps/18.md" => "Skip this step.",
      "apps/web/.koba/steps/07.md" => "Test the <b>page</b>"
    })

    {:ok, view, _} = live(conn, ~p"/steps?repo=example/repo")
    step = "#step-example-repo-7"
    assert has_element?(view, "#{step} [data-base]", "Test in the evening")
    assert has_element?(view, step, "yours, for this repository, only in Koba")
    assert has_element?(view, "#{step} [data-file='.koba/steps/07.md']", "Test first")

    child = "#{step} [data-file='apps/web/.koba/steps/07.md']"
    assert has_element?(view, child, "apps/web/.koba/steps/07.md")
    assert has_element?(view, child, "Test the <b>page</b>")
    assert has_element?(view, "#step-example-repo-18 [data-skipped]")
    refute has_element?(view, "#{step} [data-skipped]")
    refute has_element?(view, "#step-example-repo-8 [data-file]")

    # The form changes only the text in Koba.
    view |> form("#{step} form", text: "Test at noon") |> render_submit()
    assert has_element?(view, "#{step} [data-base]", "Test at noon")
    assert has_element?(view, "#{step} [data-file='.koba/steps/07.md']", "Test first")
    view |> element("#{step} button", "Remove my text") |> render_click()
    assert has_element?(view, "#{step} [data-file='.koba/steps/07.md']", "Test first")

    {:ok, view, _} = live(conn, ~p"/steps")
    refute has_element?(view, "[data-file]")
  end

  test "K19-AC9 the page shows the error of a file, and the texts of Koba", %{
    conn: conn,
    root: root
  } do
    instructions!(root, %{".koba/steps/07.md" => String.duplicate("a", 4_001)})
    {:ok, view, _} = live(conn, ~p"/steps?repo=example/repo")
    assert has_element?(view, "#steps-error", ".koba/steps/07.md is too long")
    assert has_element?(view, "#step-example-repo-7 [data-base]", Work.Steps.default(7))

    {:ok, view, _} = live(conn, ~p"/tickets/example/repo/1")
    view |> element("button", "Start") |> render_click()
    view |> form("#start-work-form", start: %{place: "headless"}) |> render_submit()
    assert has_element?(view, "#start-work", ".koba/steps/07.md is too long")
    assert Work.runs("example/repo", 1) == []
  end

  test "K19 the page says why it has no files", %{conn: conn, root: root} do
    clone = Path.join(root, "workspace/repo")
    Koba.GitFixture.git!(clone, ~w(update-ref -d refs/remotes/origin/main))
    {:ok, view, _} = live(conn, ~p"/steps?repo=example/repo")
    assert has_element?(view, "#steps-note", "no default branch")
  end

  test "K17-AC7 a device without a person starts nothing", %{conn: conn} do
    device = fn conn, headers ->
      conn = %{conn | host: "mac.example.ts.net"}
      Enum.reduce(headers, conn, fn {name, value}, conn -> put_req_header(conn, name, value) end)
    end

    forwarded = {"x-forwarded-for", "100.64.0.9"}

    {:ok, view, _} = conn |> device.([forwarded]) |> live(~p"/tickets/example/repo/1")
    refute has_element?(view, "button", "Start")
    render_click(view, "work-open", %{"repository" => "example/repo", "number" => "1"})
    refute has_element?(view, "#start-work")

    {:ok, view, _} =
      conn
      |> device.([forwarded, {"tailscale-user-login", "owner@example.test"}])
      |> live(~p"/tickets/example/repo/1")

    assert has_element?(view, "button", "Start")

    # A foreign name for the address of this computer.
    {:ok, view, _} = live(%{conn | host: "evil.example"}, ~p"/tickets/example/repo/1")
    refute has_element?(view, "button", "Start")
  end
end
