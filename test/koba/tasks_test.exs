defmodule Koba.TasksTest do
  use Koba.DataCase, async: false

  alias Koba.{Tasks, Workspace}
  alias Koba.Tasks.{Review, Schedule, Server}

  @task %{
    "id" => "daily",
    "name" => "Daily",
    "schedule" => %{"every" => "day", "at" => "09:00"},
    "checks" => ["verify"],
    "only_changes" => true
  }

  setup do
    Phoenix.PubSub.subscribe(Koba.PubSub, "tasks")
    :ok
  end

  defp config!(tasks) do
    path = Path.join(System.tmp_dir!(), "koba-#{System.unique_integer([:positive])}.json")

    File.write!(
      path,
      Jason.encode!(%{
        "schema_version" => 1,
        "tasks" => tasks,
        "repositories" => [
          %{
            "repository" => "Example/app",
            "linear_projects" => [
              %{"id" => "p1", "name" => "App"},
              %{"id" => "p3", "name" => "Shared"}
            ]
          }
        ]
      })
    )

    on_exit(fn -> File.rm(path) end)
    result = Workspace.read_config(path)
    {result, List.first(Tasks.reviews())}
  end

  defp project(id, name, type),
    do: %{
      "id" => id,
      "name" => name,
      "url" => "https://example.test/#{id}",
      "description" => "",
      "status" => %{"name" => type, "type" => type}
    }

  defp issue(project, changed),
    do: %{
      "identifier" => "APP-1",
      "title" => "Synthetic",
      "url" => "https://example.test/APP-1",
      "state" => %{"name" => "Todo", "type" => "unstarted"},
      "project" => %{"id" => project},
      "changed" => changed
    }

  defp parts(projects, issues, check \\ "failed") do
    parent = self()

    %{
      projects: fn _since, _config -> {:ok, projects, issues} end,
      checks: fn repository, checks, _since, progress ->
        steps = [
          %{"name" => "one", "state" => "passed"},
          %{"name" => "two", "state" => "running"}
        ]

        progress.(%{"repository" => repository, "results" => steps ++ [%{"name" => "three"}]})
        [item] = Repo.all(from i in Koba.Tasks.Item, where: i.name == "App")
        send(parent, {:now_at, item.steps["checks"]["text"]})

        send(parent, {:checked, repository, checks})

        %{
          "repository" => repository,
          "commits" => [],
          "results" => [
            %{
              "name" => "verify",
              "state" => check,
              "seconds" => 1,
              "output" => "synthetic output"
            }
          ]
        }
      end,
      write: fn model, prompt, data ->
        send(parent, {:written, model, prompt, data})
        {:ok, "Report about #{data.project}"}
      end
    }
  end

  defp server!(work, options \\ []),
    do: start_supervised!({Koba.Tasks.Supervisor, [work: work, tick?: false] ++ options})

  defp utc(local), do: Schedule.to_utc(local)

  defp tick(now) do
    send(Server, {:tick, now})
    _ = :sys.get_state(Server)
    :ok
  end

  defp finish(pid) do
    ref = Process.monitor(pid)
    send(pid, :finish)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}
    _ = :sys.get_state(Server)
  end

  # A run that waits until the test ends it.
  defp slow(parent) do
    fn run, task ->
      send(parent, {:began, task["id"], self()})

      receive do
        :finish -> Tasks.close(run.id, "done")
      end
    end
  end

  test "the file refuses a task with an error" do
    assert {:ok, task} = config!([@task])
    assert task["model"] == "claude-opus-5-6"

    for {change, text} <- [
          {%{"schedule" => %{"every" => "day"}}, "schedule"},
          {%{"checks" => ["--help"]}, "checks"},
          {%{"model" => "other"}, "model"},
          {%{"id" => "read-tickets"}, "id"},
          {%{"projects" => "all"}, "projects"},
          {%{"publish" => true}, "unknown field"}
        ] do
      assert {{:error, message}, _} = config!([Map.merge(@task, change)])
      assert message =~ text
    end

    assert {{:error, "tasks: two" <> _}, _} = config!([@task, @task])
  end

  test "selects started projects, and those with a change" do
    projects = [
      project("1", "Started", "started"),
      project("2", "Changed", "backlog"),
      project("3", "Quiet", "backlog"),
      project("4", "Finished", "completed"),
      project("5", "Private", "started")
    ]

    issues = [issue("2", true), issue("3", false), issue("4", true)]
    task = %{"projects" => "started", "skip_projects" => ["private"]}

    assert ~w(Changed Started) = projects |> Review.select(issues, task) |> Enum.map(& &1["name"])

    assert ~w(Changed Quiet Started) =
             projects
             |> Review.select(issues, %{task | "projects" => "open"})
             |> Enum.map(& &1["name"])
  end

  test "K12-AC6 a review writes a report for each project, and publishes nothing" do
    {:ok, task} = config!([@task])
    run = Tasks.open("daily", "manual")

    :ok =
      Review.run(
        run,
        task,
        parts([project("p1", "App", "started"), project("p2", "Quiet", "started")], [])
      )

    assert_received {:checked, "Example/app", ["verify"]}
    # K13-AC4: the step that runs now.
    assert_received {:now_at, "two (2 of 3)"}
    assert_received {:written, "claude-opus-5-6", _, %{project: "App"}}
    refute_received {:written, _, _, %{project: "Quiet"}}

    assert [%{state: "done", items: [app, quiet]} = run] = runs("daily")
    assert app.report == "Report about App"
    assert app.steps["checks"]["state"] == "problem"
    assert app.steps["publish"]["state"] == "skipped"
    assert app.steps["publish"]["text"] =~ "by hand"
    assert quiet.report == nil
    assert quiet.steps["report"]["text"] == "No change"

    assert [
             {"projects", "done"},
             {"checks", "problem"},
             {"report", "done"},
             {"publish", "skipped"}
           ] =
             for(step <- Tasks.progress(task, run), do: {step.key, step.state})
  end

  test "K16-AC4 two projects with one repository share its checks" do
    {:ok, task} = config!([@task])
    start_supervised!({Koba.Tasks.Lanes, measure: fn -> 0 end})
    projects = [project("p1", "App", "started"), project("p3", "Shared", "started")]
    :ok = Review.run(Tasks.open("daily", "manual"), task, parts(projects, []))

    assert_received {:checked, "Example/app", ["verify"]}
    refute_received {:checked, _, _}
    assert [%{items: [one, two]}] = runs("daily")
    assert one.checks != []
    assert one.checks == two.checks
  end

  test "an error of the model stays with its project" do
    {:ok, task} = config!([@task])
    projects = [project("p1", "App", "started"), project("p2", "Other", "started")]

    write = fn
      _, _, %{project: "App"} -> {:error, "No login"}
      _, _, _ -> {:ok, "Fine"}
    end

    parts = %{parts(projects, [issue("p2", true)]) | write: write}
    :ok = Review.run(Tasks.open("daily", "manual"), task, parts)

    assert [%{state: "failed", error: "1 of 2 projects" <> _, items: [app, other]}] =
             runs("daily")

    assert app.steps["report"]["text"] == "No login"
    assert other.report == "Fine"
  end

  test "an error of Linear closes the run" do
    {:ok, task} = config!([@task])
    parts = %{parts([], []) | projects: fn _, _ -> {:error, :no_linear_key} end}
    :ok = Review.run(Tasks.open("daily", "manual"), task, parts)
    assert [%{state: "failed", steps: steps}] = runs("daily")
    assert steps["projects"]["text"] == "There is no Linear key"
  end

  test "K12-AC4 a time that passed runs once, and a new schedule waits" do
    config!([@task])
    server!(slow(self()))

    tick(utc(~N[2026-12-26 11:00:00]))
    refute_received {:began, _, _}

    # Koba was off for three days.
    tick(utc(~N[2026-12-29 11:00:00]))
    assert_receive {:began, "daily", pid}
    finish(pid)

    tick(utc(~N[2026-12-29 11:01:00]))
    refute_received {:began, _, _}
    assert [%{trigger: "schedule", slot: slot}] = runs("daily")
    assert slot == utc(~N[2026-12-29 09:00:00])
  end

  test "K16-AC5 another task starts at once, and a second run of the same task waits" do
    config!([@task, %{@task | "id" => "second"}])
    server!(slow(self()))
    task = Tasks.find("daily")
    assert {:ok, :started} = Tasks.start(task)
    assert {:ok, :started} = Tasks.start(Tasks.find("second"))
    assert_receive {:began, "daily", first}
    assert_receive {:began, "second", second}

    assert {:ok, :queued} = Tasks.start(task)
    assert {:ok, :queued} = Tasks.start(task)
    assert [%{number: number, about: "a new run"}] = Tasks.queue()
    refute_received {:began, "daily", _}

    Tasks.remove(number)
    assert Tasks.queue() == []
    assert {:ok, :queued} = Tasks.start(task)
    finish(first)
    assert_receive {:began, "daily", again}
    assert Tasks.queue() == []
    for pid <- [second, again], do: finish(pid)
  end

  test "K12-AC8 a pause stops the schedule, not the start by hand" do
    {:ok, task} = config!([@task])
    server!(slow(self()))
    tick(utc(~N[2026-12-26 08:00:00]))
    Tasks.pause(task, true)
    tick(DateTime.add(DateTime.utc_now(:second), 2, :day))
    refute_received {:began, _, _}
    assert Tasks.next(task, nil, true) == nil

    assert {:ok, :started} = Tasks.start(task)
    assert_receive {:began, "daily", pid}
    finish(pid)
  end

  test "K12-AC7 a stop closes the run and its open steps" do
    {:ok, task} = config!([@task])
    parent = self()

    server!(fn run, _task ->
      Tasks.step(run, "projects", "running")
      send(parent, {:began, self()})
      Process.sleep(:infinity)
    end)

    {:ok, :started} = Tasks.start(task)
    assert_receive {:began, pid}
    ref = Process.monitor(pid)
    [run] = runs("daily")
    assert :ok = Tasks.stop(run.id)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}
    _ = :sys.get_state(Server)

    assert [%{state: "stopped", finished_at: %DateTime{}} = run] = runs("daily")
    assert run.steps["projects"]["state"] == "stopped"
    assert {:error, _} = Tasks.stop(run.id)
  end

  @tag :capture_log
  test "a run that ends with an error is not open" do
    {:ok, task} = config!([@task])
    server!(fn _run, _task -> raise "synthetic" end)
    {:ok, :started} = Tasks.start(task)
    wait_for("failed")
  end

  defp wait_for(state) do
    case runs("daily") do
      [%{state: ^state}] ->
        :ok

      _ ->
        assert_receive {:task_changed, _}, 2_000
        wait_for(state)
    end
  end

  test "K12-AC7 an open run is interrupted when Koba starts" do
    Tasks.open("daily", "manual")
    server!(slow(self()))
    assert [%{state: "interrupted"}] = runs("daily")
    refute_received {:began, _, _}
  end

  test "a read saves its steps, and an error does not stop the next one" do
    Tasks.record("read-workspace", "manual", [
      {"file", fn -> {:error, "not valid"} end},
      {"repositories", fn -> :ok end}
    ])

    assert [%{state: "failed", trigger: "manual"} = run] = runs("read-workspace")

    assert [%{state: "failed", text: "not valid"}, %{state: "done"}] =
             Tasks.progress(Tasks.find("read-workspace"), run)
  end

  defp runs(task_id) do
    {runs, _count} = Tasks.history(task_id, 100)
    Repo.preload(runs, :items)
  end
end
