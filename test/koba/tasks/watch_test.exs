defmodule Koba.Tasks.WatchTest do
  use KobaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Koba.{Command, Repo, Tasks}
  alias Koba.Tasks.{Run, Span, Trace, Watch, Watcher}

  @start ~U[2026-12-01 09:00:00Z]

  # A run of `seconds` with one check in it.
  defp run!(seconds, options \\ []) do
    state = options[:state] || "done"

    run =
      Repo.insert!(%Run{
        task_id: options[:task] || "read-pulls",
        trigger: "schedule",
        state: state,
        started_at: @start,
        finished_at: if(state != "running", do: DateTime.add(@start, seconds))
      })

    if check = options[:check], do: span!(run, check, seconds)
    run
  end

  defp span!(run, state, seconds) do
    start = DateTime.add(@start, 0, :microsecond) |> Map.put(:microsecond, {0, 6})

    Repo.insert!(%Span{
      run_id: run.id,
      kind: "check",
      name: "checks:test",
      subject: "Example/app checks:test",
      state: state,
      log: "synthetic log",
      active_at: start,
      started_at: start,
      finished_at: if(state != "running", do: DateTime.add(start, seconds))
    })
  end

  defp look(now \\ @start), do: Watch.look(@start, now)
  defp kinds(alerts), do: Enum.map(alerts, &{&1.kind, &1.subject})

  test "K14-AC4 a slower run gives one warning, until the time is good again" do
    for _ <- 1..5, do: run!(60)
    assert look() == []
    run!(100)
    assert [{"slower", ""}] = kinds(look())
    run!(110)
    assert look() == []
    assert [%{text: text}] = Watch.open_alerts()
    assert text == "Read the pull requests took 1 min 40 s. It usually takes 1 min 0 s"
    run!(60)
    look()
    assert Watch.open_alerts() == []
  end

  test "K14-AC4 four runs, or a few seconds more, are not enough" do
    assert Watch.slower("a", 100, [60, 60, 60, 60]) == nil
    assert Watch.slower("a", 15, [2, 2, 2, 2, 2]) == nil
    assert Watch.slower("a", 85, [60, 60, 60, 60, 60]) == nil
    assert Watch.slower("a", 95, [60, 60, 60, 60, 60]) != nil
  end

  test "K14-AC5 a check that failed after it passed gives one warning" do
    run!(5, task: "daily", check: "failed")
    assert look() == []
    run!(5, task: "daily", check: "done")
    look()
    run!(5, task: "daily", check: "failed")
    assert [{"worse", "Example/app checks:test"}] = kinds(look())
    run!(5, task: "daily", check: "failed")
    assert look() == []
    assert [_] = Watch.open_alerts()
    run!(5, task: "daily", check: "done")
    look()
    assert Watch.open_alerts() == []
  end

  test "K14-AC5 a review that failed gives a warning at once, and a read after two times" do
    run!(5, task: "daily", state: "failed")
    assert [{"worse", ""}] = kinds(look())
    run!(5, state: "failed")
    assert look() == []
    run!(5, state: "failed")
    assert [{"worse", ""}] = kinds(look())
    # The owner stopped this one, so it says nothing.
    run!(5, task: "weekly", state: "stopped", check: "stopped")
    assert look() == []
  end

  test "K14-AC6 a check without output is stuck, but not after a sleep of the computer" do
    run = run!(0, task: "daily", state: "running", check: "running")
    later = DateTime.add(@start, 11, :minute)
    assert look(DateTime.add(@start, 9, :minute)) == []
    assert Watch.look(DateTime.add(@start, 5, :minute), later) == []
    assert [{"stuck", "Example/app checks:test"}] = kinds(look(later))
    assert look(later) == []

    # The owner closes it, and it stays closed for this run.
    [alert] = Watch.open_alerts()
    Watch.dismiss(alert.id)
    assert look(later) == []

    # After an hour, the whole run is too long. The end of the run closes the warning.
    assert [{"stuck", ""}] = kinds(look(DateTime.add(@start, 61, :minute)))
    Tasks.close(run.id, "stopped")
    look()
    assert Watch.open_alerts() == []
    assert %{state: "stopped"} = Repo.one!(Span)
  end

  test "K14-AC7 shows one notification for all new warnings" do
    parent = self()
    alert = %Koba.Tasks.Alert{task_id: "read-pulls", text: "It took 9 s"}
    Watcher.notify([], &send(parent, {&1, &2}))
    Watcher.notify([alert, alert, alert], &send(parent, {&1, &2}))
    assert_received {"Koba: Read the pull requests", "It took 9 s. And 2 more"}
    refute_received _
  end

  test "K14-AC2 the log grows while the program runs, and has no key" do
    run = Tasks.open("daily", "manual")
    Trace.attach(run)
    parent = self()

    Trace.span("project", "App", fn _ ->
      Trace.span("check", "checks:test", "Example/app checks:test", fn log ->
        log.("half token=abcdefghijkl")
        [{0, _}, {1, open}] = Trace.tree(run.id)
        send(parent, {:open, open.state, Trace.log(open.id, run.id)})
        {:ok, state: "failed", log: "full\0", attributes: %{"exit status" => 1}}
      end)

      {:ok, []}
    end)

    Trace.attach(nil)
    assert_received {:open, "running", "half token=[removed]"}
    assert [{0, %{state: "done"}}, {1, check}] = Trace.tree(run.id)
    assert %{state: "failed", attributes: %{"exit status" => 1}} = check
    assert Trace.log(check.id, run.id) == "full"
  end

  test "K14-AC2 a program gives its output while it runs" do
    parent = self()
    script = "echo one; sleep 2.1; echo two; echo three"
    assert {output, 0} = Command.run(["sh", "-c", script], progress: &send(parent, {:log, &1}))
    assert output == "one\ntwo\nthree\n"
    assert_received {:log, "one\ntwo" <> _}
  end

  test "K14-AC1, AC2, AC3 the page has the history, the trace, and the metrics", %{conn: conn} do
    for _ <- 1..59, do: run!(60)
    run = run!(100, check: "failed")
    look()

    {:ok, view, _} = live(conn, ~p"/tasks/read-pulls")
    assert has_element?(view, "#alerts [data-alert=slower]")
    assert has_element?(view, "#metrics [data-bar=done]")
    assert has_element?(view, "[data-metric='Example/app checks:test']", "1 of 1")
    assert has_element?(view, "[data-fact=Time]", "1 min 40 s")

    [{0, span}] = Trace.tree(run.id)
    refute has_element?(view, "[data-log]")
    view |> element("#span-#{span.id} button") |> render_click()
    assert has_element?(view, "#span-#{span.id} [data-log] pre", "synthetic log")

    first = Repo.aggregate(Run, :min, :id)
    assert has_element?(view, "#runs", "60 until now")
    refute has_element?(view, "#run-#{first}")
    view |> element("#more-runs") |> render_click()
    assert has_element?(view, "#run-#{first}")

    view |> element("[data-alert=slower] button") |> render_click()
    refute has_element?(view, "#alerts")
  end
end
