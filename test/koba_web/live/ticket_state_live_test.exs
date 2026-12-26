defmodule KobaWeb.TicketStateLiveTest do
  use KobaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Koba.{Cleanup, Observer, Repo, Work}
  alias Koba.Tickets.Issue
  alias Koba.Work.{Question, Run}

  @page "/tickets/example/repo/1"
  @now ~U[2026-12-26 10:00:00Z]

  setup do
    start_supervised!(Koba.Jido)
    observe([issue(1), issue(2)])
    :ok
  end

  defp issue(number, fields \\ []) do
    struct!(
      %Issue{
        number: number,
        title: "Synthetic #{number}",
        url: "https://example.test/issues/#{number}",
        created_at: ~U[2026-12-14 08:00:00Z],
        board_status: "In Progress",
        comments: [
          %{
            body: "The owner must decide: CSV or JSON?",
            url: "https://example.test/issues/#{number}#c1",
            created_at: ~U[2026-12-15 08:00:00Z]
          }
        ]
      },
      fields
    )
  end

  defp observe(issues),
    do: :ok = Observer.observe("example/repo", fn _ -> {:ok, %{issues: issues, tags: []}} end)

  defp close(numbers) do
    closed =
      for number <- numbers,
          do: %{
            "repository" => "Example/repo",
            "number" => number,
            "title" => "Synthetic",
            "url" => "https://example.test/issues/#{number}",
            "closed_at" => "2026-12-25T10:00:00Z"
          }

    :ok = Cleanup.observe(fn -> %{items: [], shared: []} end, fn -> {:ok, closed} end)
  end

  defp agent(fields) do
    Repo.insert!(
      struct!(
        %Run{
          id: Ecto.UUID.generate(),
          repository: "example/repo",
          number: "1",
          title: "Synthetic 1",
          place: "headless",
          clone: "repo",
          folder: ".worktrees/GH-1-synthetic",
          branch: "fix/GH-1-synthetic",
          state: "working",
          step: 7,
          started_at: @now,
          changed_at: @now
        },
        fields
      )
    )
  end

  defp ask(run) do
    Repo.insert!(%Question{
      run_id: run.id,
      repository: run.repository,
      number: run.number,
      step: run.step,
      line: 1,
      position: 1,
      parts: Koba.AgentFixture.question(),
      state: "open",
      asked_at: @now
    })
  end

  test "K1-AC9 the agent decides the badge, Waiting for you, and Home at once", %{conn: conn} do
    {:ok, ticket, _} = live(conn, @page)
    {:ok, list, _} = live(conn, ~p"/tickets")
    {:ok, home, _} = live(conn, ~p"/")
    assert has_element?(ticket, "[data-state-badge]", "waiting answer")
    assert has_element?(list, "#waiting-for-you", "Synthetic 1")
    assert has_element?(home, "#home-example-repo", "2 for you")

    run = agent([])
    Work.broadcast()
    assert has_element?(ticket, "[data-state-badge]", "building")
    assert has_element?(list, "#ticket-example-repo-1 [data-state-badge]", "building")
    assert has_element?(list, "#ticket-example-repo-1 [data-wait=agent]")
    refute has_element?(list, "#waiting-for-you", "Synthetic 1")
    assert has_element?(list, "#waiting-for-you", "Synthetic 2")
    refute has_element?(home, "#waiting-for-you", "Synthetic 1")
    assert has_element?(home, "#home-example-repo", "1 for you")

    ask(run)
    Work.update(run, state: "waits")
    assert has_element?(ticket, "[data-state-badge]", "waiting answer")
    assert has_element?(list, "#ticket-example-repo-1 [data-state-badge]", "waiting answer")
    assert has_element?(list, "#waiting-for-you", "Which format does the export use?")
    assert has_element?(home, "#home-example-repo", "2 for you")
  end

  test "K1-AC10 a closed issue is done, also when its agent stopped at step 11", %{conn: conn} do
    agent(state: "waits", step: 11)
    observe([issue(2)])
    close([1])

    {:ok, view, _} = live(conn, @page)
    assert has_element?(view, "[data-state-badge]", "done")
    assert has_element?(view, "#steps li[aria-current=step]", "Published and reported")
  end

  test "K1-AC10 an issue that is Done on the board is done", %{conn: conn} do
    agent(state: "waits", step: 11)
    observe([issue(1, board_status: "Done"), issue(2)])

    {:ok, view, _} = live(conn, @page)
    assert has_element?(view, "[data-state-badge]", "done")

    {:ok, view, _} = live(conn, ~p"/tickets")
    assert has_element?(view, "#ticket-example-repo-1 [data-state-badge]", "done")
    assert has_element?(view, "#ticket-example-repo-1 [data-step='20']")
    refute has_element?(view, "#waiting-for-you", "Synthetic 1")
    # The tickets that still need work are first.
    assert has_element?(view, "#ticket-example-repo-2 + #ticket-example-repo-1")
  end

  test "K1-AC11 an issue that is open again is not done", %{conn: conn} do
    close([1])
    {:ok, view, _} = live(conn, @page)
    assert has_element?(view, "[data-state-badge]", "waiting answer")
  end
end
