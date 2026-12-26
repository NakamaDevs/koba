defmodule KobaWeb.TasksLiveTest do
  use KobaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Koba.{Repo, Tasks, Workspace}

  setup do
    path = Path.join(System.tmp_dir!(), "koba-#{System.unique_integer([:positive])}.json")
    schedule = %{"every" => "week", "on" => "monday", "at" => "10:00"}
    task = %{"id" => "weekly", "name" => "Weekly review", "schedule" => schedule}

    discord = %{
      "url" => "https://oshaberi.example.com",
      "guild" => "12345",
      "threads" => %{"One" => "67890"}
    }

    file = %{"schema_version" => 1, "tasks" => [task], "discord" => discord}
    File.write!(path, Jason.encode!(file))
    on_exit(fn -> File.rm(path) end)
    :ok = Workspace.read_config(path)
  end

  defp server!(work),
    do: start_supervised!({Koba.Tasks.Supervisor, work: work, tick?: false})

  # A server whose step by hand uses these parts, and tells the test when it starts.
  defp step_server!(parts) do
    parent = self()

    step = fn run, task, key, ids ->
      send(parent, {:began, self()})
      receive do: (:go -> Koba.Tasks.Review.run_step(run, task, key, ids, parts))
    end

    start_supervised!({Koba.Tasks.Supervisor, step: step, tick?: false})
  end

  defp go do
    assert_receive {:began, pid}
    ref = Process.monitor(pid)
    send(pid, :go)
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
  end

  # A run that ended, with the report of One and without the report of Two.
  defp ended_run do
    run = Tasks.open("weekly", "manual")
    run = Tasks.step(run, "projects", "done", "2 projects")

    [one, two] =
      Tasks.add_items(run, [%{"name" => "One", "url" => "u1"}, %{"name" => "Two", "url" => "u2"}])

    one = Tasks.step(one, "checks", "done")
    one = Tasks.step(one, "report", "done", nil, report: "Report about One")
    Tasks.step(one, "publish", "skipped", "Publish it by hand")
    two = Tasks.step(two, "checks", "done")
    Tasks.step(two, "report", "skipped", "No change")
    Tasks.close(run.id, "done")
    old = DateTime.add(DateTime.utc_now(:second), -7200)

    Repo.update_all(Koba.Tasks.Run,
      set: [started_at: old, finished_at: DateTime.add(old, 60), judged: true]
    )

    {Tasks.get_run("weekly", run.id), one, two}
  end

  test "K15-AC1 AC2 AC6 runs a skipped step by hand, and says so", %{conn: conn} do
    project = %{"id" => "p2", "name" => "Two", "url" => "u2", "status" => %{"name" => "Started"}}
    write = fn _, _, _ -> {:ok, "New report"} end
    step_server!(%{projects: fn _, _ -> {:ok, [project], []} end, write: write})
    {run, one, two} = ended_run()
    {:ok, view, _} = live(conn, ~p"/tasks/weekly")

    # The card runs only the project that skipped the step.
    assert has_element?(view, "#run-step-report", "Run for 1 project")
    refute has_element?(view, "#run-step-projects")
    view |> element("#run-step-report") |> render_click()
    assert has_element?(view, "#stop")

    # K16-AC5: a step in the same run waits, and the page can remove it.
    view |> element("#item-#{one.id} button[phx-value-key=checks]") |> render_click()
    assert has_element?(view, "#queue [data-job]", "Run the checks, 1 project, waits")
    view |> element("#queue [data-job] button") |> render_click()
    refute has_element?(view, "#queue [data-job]")
    go()

    assert has_element?(view, "#item-#{two.id} [data-step=report] [data-task-state=done]")
    assert has_element?(view, "#item-#{two.id} [data-step=report] [data-by-hand]", "skipped")
    refute has_element?(view, "#item-#{one.id} [data-by-hand]")
    assert has_element?(view, "#step-report [data-by-hand]", "By hand for 1 of 2 projects")
    assert has_element?(view, "#trace", "By hand: Write the report")
    refute has_element?(view, "#item-#{two.id} [data-report]")
    view |> element("#more-#{two.id} button[phx-click=open-item]") |> render_click()
    assert has_element?(view, "#item-#{two.id} [data-report]", "New report")
    assert has_element?(view, "#item-#{two.id} [data-step=publish]", "Publish it by hand")

    after_step = Tasks.get_run("weekly", run.id)
    assert after_step.state == "done"
    assert after_step.finished_at == run.finished_at
  end

  test "K15-AC3 publishes only after the confirmation", %{conn: conn} do
    System.put_env("OSHABERI_API_TOKEN", "test")
    on_exit(fn -> System.delete_env("OSHABERI_API_TOKEN") end)
    parent = self()

    step_server!(%{
      publish: fn _, _, _, item, options ->
        if options[:dry?] do
          {:dry, "The message of #{item.name}"}
        else
          send(parent, {:sent, item.name})
          {:ok, "https://discord.com/channels/12345/67890"}
        end
      end
    })

    {_run, one, two} = ended_run()
    {:ok, view, _} = live(conn, ~p"/tasks/weekly")
    render_click(view, "publish", %{})
    view |> element("#run-step-publish") |> render_click()
    assert has_element?(view, "#confirm [data-confirm=One] a[href*='67890']")
    refute has_element?(view, "#confirm [data-confirm=Two]")
    refute_received {:began, _}

    # K16-AC7: a dry run shows the message, and the report can still go out.
    view |> element("#dry-run") |> render_click()
    go()
    refute_received {:sent, _}
    assert has_element?(view, "#item-#{one.id} [data-step=publish] [data-task-state=tried]")
    assert has_element?(view, "#item-#{one.id} [data-step=publish] [data-by-hand]", "Dry run")
    assert has_element?(view, "#item-#{one.id} [data-preview] pre", "The message of One")
    assert has_element?(view, "#step-publish[data-state=tried]")
    refute has_element?(view, "#step-publish [data-by-hand]")
    view |> element("#run-step-publish") |> render_click()

    view |> element("#publish") |> render_click()
    refute has_element?(view, "#confirm")
    go()
    assert_received {:sent, "One"}
    assert has_element?(view, "#item-#{one.id} [data-step=publish] [data-task-state=done]")
    assert has_element?(view, "#item-#{one.id} [data-step=publish] a[href*='67890']")
    assert has_element?(view, "#step-publish [data-by-hand]")

    # A report goes out one time, and a project without a report has nothing to publish.
    refute has_element?(view, "#run-step-publish")

    for item <- [one, two],
        do: render_click(view, "step", %{"key" => "publish", "item" => "#{item.id}"})

    refute has_element?(view, "#confirm")
  end

  test "K15-AC4 K27-AC1 says what is missing before a publication", %{conn: conn} do
    ended_run()
    {:ok, view, _} = live(conn, ~p"/tasks/weekly")
    view |> element("#run-step-publish") |> render_click()
    assert has_element?(view, "#publish-problem", "OSHABERI_API_TOKEN")
    assert has_element?(view, "#publish-problem .lucide-circle-exclamation-point")
    assert has_element?(view, "#publish[disabled]")
  end

  test "K27-AC1 the error of a run has its icon", %{conn: conn} do
    run = Tasks.open("weekly", "manual")
    Tasks.close(run.id, "failed", "Linear did not answer")
    {:ok, view, _} = live(conn, ~p"/tasks/weekly")
    assert has_element?(view, "#run-error", "Linear did not answer")
    assert has_element?(view, "#run-error .lucide-circle-exclamation-point")
  end

  test "a page loads at most one time for each pause" do
    Application.put_env(:koba, :page_pause, 10)
    on_exit(fn -> Application.put_env(:koba, :page_pause, 0) end)
    parent = self()
    load = &(send(parent, :load) && &1)

    socket =
      Enum.reduce(1..50, %Phoenix.LiveView.Socket{}, fn _, s -> KobaWeb.Refresh.soon(s, load) end)

    assert_received :load
    refute_received :load
    assert_receive :refresh
    socket = KobaWeb.Refresh.due(socket, load)
    assert_received :load
    assert_receive :refresh
    assert KobaWeb.Refresh.due(socket, load).assigns.refresh == nil
    refute_received :load
  end

  test "a read that broke does not stay open" do
    broken = Tasks.open("read-tickets", "schedule")
    Tasks.record("read-tickets", "schedule", [{"tickets", fn -> :ok end}])
    assert Tasks.get_run("read-tickets", broken.id).state == "interrupted"
  end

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

    for id <- ~w(read-tickets read-pulls read-workspace read-leftovers read-tasks read-sessions) do
      assert has_element?(view, "#task-#{id}", "Every 30 minutes")
    end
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
    assert has_element?(page, "#run", "Run after this one")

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
    # K16-AC6: the report and the checks come when the project is open.
    refute has_element?(view, "#item-#{two.id} pre")
    view |> element("#more-#{two.id} button[phx-click=open-item]") |> render_click()
    assert has_element?(view, "#item-#{two.id} [data-report]", "Report about Two")
    assert has_element?(view, "#item-#{two.id} pre", "<b>no</b>")
    refute has_element?(view, "#item-#{two.id} pre b")
    assert has_element?(view, "#item-#{two.id} [data-check=verify][open] pre", "mix test")

    # K13-AC5: the code of Koba's own steps.
    assert has_element?(view, "#code-projects pre", "projects(")
    assert has_element?(view, "#code-checks pre", "mise run checks:")
    assert has_element?(view, "#code-report pre", "# System prompt")
    assert has_element?(view, "#code-publish a", "lib/koba/tasks/publisher.ex")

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
