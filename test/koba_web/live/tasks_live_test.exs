defmodule KobaWeb.TasksLiveTest do
  use KobaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Koba.{Repo, Tasks, Workspace}

  setup do
    path = Path.join(System.tmp_dir!(), "koba-#{System.unique_integer([:positive])}.json")
    schedule = %{"every" => "week", "on" => "monday", "at" => "10:00"}
    task = %{"id" => "weekly", "name" => "Weekly review", "schedule" => schedule}
    File.write!(path, Jason.encode!(%{"schema_version" => 1, "tasks" => [task]}))
    on_exit(fn -> File.rm(path) end)
    :ok = Workspace.read_config(path)
  end

  defp server!(work),
    do: start_supervised!({Koba.Tasks.Supervisor, work: work, tick?: false})

  test "K12-AC1 shows all tasks, with the schedule, the next time, and the last run", %{
    conn: conn
  } do
    Tasks.record("read-tickets", "schedule", [{"tickets", fn -> :ok end}])
    {:ok, view, _} = live(conn, ~p"/tasks")

    assert has_element?(view, "header a", "Tasks")
    assert has_element?(view, "#reviews #task-weekly", "Every Monday at 10:00")
    assert has_element?(view, "#task-weekly [data-column=next]", "Mon ")
    assert has_element?(view, "#task-weekly [data-column=last]", "No run yet")
    assert has_element?(view, "#reads #task-read-tickets [data-task-state=done]")
    assert has_element?(view, "#task-read-leftovers", "Every hour")
  end

  test "K12-AC2 starts a task by hand, and shows the run without a reload", %{conn: conn} do
    parent = self()

    server!(fn run, _task ->
      Tasks.step(run, "projects", "running")
      send(parent, {:began, self()})

      receive do
        :finish -> Tasks.close(run.id, "done")
      end
    end)

    {:ok, list, _} = live(conn, ~p"/tasks")
    {:ok, page, _} = live(conn, ~p"/tasks/weekly")
    assert has_element?(page, "#workflow", "No run yet")

    list |> element("#run-weekly") |> render_click()
    assert_receive {:began, pid}
    assert has_element?(list, "#task-weekly", "Step 1 of 4: Find the active projects")
    assert has_element?(list, "#run-weekly[disabled]")
    assert has_element?(page, "#step-projects[data-state=running]")
    assert has_element?(page, "#stop")
    refute has_element?(page, "#run")

    ref = Process.monitor(pid)
    send(pid, :finish)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}
    assert has_element?(page, "#workflow [data-task-state=done]")
    assert has_element?(page, "#run")
  end

  test "K12-AC3 shows the step of each project, its report, and its failed check", %{conn: conn} do
    run = Tasks.open("weekly", "manual")
    run = Tasks.step(run, "projects", "done", "2 projects")
    [one, two] = Tasks.add_items(run, [%{"name" => "One"}, %{"name" => "Two"}])
    Tasks.step(one, "checks", "running")

    check = %{
      "name" => "verify",
      "state" => "failed",
      "seconds" => 3,
      "output" => "<b>no</b>",
      "code" => "mix test"
    }

    checks = [%{"repository" => "Example/two", "results" => [check]}]
    two = Tasks.step(two, "checks", "problem", "1 of 1 failed", checks: checks)
    two = Tasks.step(two, "report", "done", nil, report: "Report about Two")
    Tasks.step(two, "publish", "skipped", "Off. The report is only here")

    {:ok, view, _} = live(conn, ~p"/tasks/weekly")
    assert has_element?(view, "#step-projects[data-state=done]", "2 projects")
    assert has_element?(view, "#step-checks[data-state=running]", "1 of 2 projects")
    assert has_element?(view, "#step-report[data-state=waiting]", "1 of 2 projects")
    assert has_element?(view, "#item-#{one.id} [data-step=checks] [data-task-state=running]")
    assert has_element?(view, "#item-#{one.id} [data-step=report] [data-task-state=waiting]")
    assert has_element?(view, "#item-#{two.id} [data-step=publish]", "Off")
    assert has_element?(view, "#item-#{two.id} [data-report]", "Report about Two")
    assert has_element?(view, "#item-#{two.id} pre", "<b>no</b>")
    refute has_element?(view, "#item-#{two.id} pre b")
    assert has_element?(view, "#item-#{two.id} [data-check=verify][open] pre", "mix test")

    # K13-AC5: the code of Koba's own steps.
    assert has_element?(view, "#code-projects pre", "projects(")
    assert has_element?(view, "#code-checks pre", "mise run checks:")
    assert has_element?(view, "#code-report pre", "# System prompt")
    assert has_element?(view, "#code-publish a", "lib/koba/tasks/review.ex")

    # A step that did not start waits only while the run is open.
    Tasks.close(run.id, "stopped")
    assert has_element?(view, "#item-#{one.id} [data-step=checks] [data-task-state=stopped]")
    assert has_element?(view, "#item-#{one.id} [data-step=report] [data-task-state=skipped]")
    assert has_element?(view, "#step-checks[data-state=stopped]")
  end

  test "opens an older run", %{conn: conn} do
    [old, _new] =
      for state <- ~w(failed done) do
        run = Tasks.open("weekly", "manual")
        Tasks.close(run.id, state)
        run
      end

    {:ok, view, _} = live(conn, ~p"/tasks/weekly")
    assert has_element?(view, "#workflow [data-task-state=done]")
    view |> element("#run-#{old.id}") |> render_click()
    assert has_element?(view, "#workflow [data-task-state=failed]")
  end

  test "K12-AC8 pauses a review, but not a read", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/tasks/weekly")
    view |> element("#pause") |> render_click()
    assert has_element?(view, "#schedule", "Paused")
    assert Repo.aggregate(Koba.Tasks.Run, :count) == 0

    {:ok, view, _} = live(conn, ~p"/tasks/read-pulls")
    refute has_element?(view, "#pause")
    render_click(view, "pause", %{})
    refute has_element?(view, "#schedule", "Paused")
  end

  test "K12-AC8 an unknown task goes back to the list", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/tasks"}}} = live(conn, ~p"/tasks/none")
  end
end
