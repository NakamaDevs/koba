defmodule Koba.Tasks do
  @moduledoc """
  The tasks that Koba does at fixed times, and their runs. See `docs/specs/k12-tasks.md`.

  A review comes from `tasks` in `koba.json`. A read is one of Koba's own regular reads.
  """

  import Ecto.Query, only: [from: 2]

  alias Koba.{Repo, Workspace}
  alias Koba.Tasks.{Checks, Item, Publisher, Run, Schedule, Server, Setting, Span, Trace, Writer}

  @topic "tasks"

  # One interval for all the reads, so that they do not load the computer or GitHub.
  @read_minutes 30

  @reads [
    %{
      "id" => "read-tickets",
      "name" => "Read the tickets",
      "about" => "Reads the open tickets of GitHub and Linear.",
      "minutes" => @read_minutes,
      "steps" => [{"tickets", "Read each repository"}],
      "process" => Koba.Observer.Poller
    },
    %{
      "id" => "read-pulls",
      "name" => "Read the pull requests",
      "about" => "Reads the open pull requests, and the merged ones that are new.",
      "minutes" => @read_minutes,
      "steps" => [{"pulls", "Read each repository"}],
      "process" => Koba.Pulls.Poller
    },
    %{
      "id" => "read-workspace",
      "name" => "Read the workspace",
      "about" => "Reads koba.json, the counts of GitHub, and the clones on this computer.",
      "minutes" => @read_minutes,
      "steps" => [{"file", "Read koba.json"}, {"repositories", "Read GitHub and the clones"}],
      "process" => Koba.Workspace.Poller
    },
    %{
      "id" => "read-leftovers",
      "name" => "Read the leftovers",
      "about" => "Finds what closed tickets left on this computer. It removes nothing.",
      "minutes" => @read_minutes,
      "steps" => [{"leftovers", "Read the closed tickets and the disk"}],
      "process" => Koba.Cleanup.Poller
    },
    %{
      "id" => "read-tasks",
      "name" => "Read the repository tasks",
      "about" => "Reads the mise tasks of each clone, with their code. It runs none of them.",
      "minutes" => @read_minutes,
      "steps" => [{"tasks", "Read the default branch of each clone"}],
      "process" => Koba.Tasks.CatalogPoller
    },
    %{
      "id" => "read-sessions",
      "name" => "Read the agent sessions",
      "about" =>
        "Reads the Entire checkpoints of each clone, without the network. It changes nothing there.",
      "minutes" => @read_minutes,
      "steps" => [
        {"checkpoints", "Read the new checkpoints"},
        {"titles", "Read the titles of the changed sessions"}
      ],
      "process" => Koba.Sessions.Poller
    }
  ]

  @review_steps [
    {"projects", "Find the active projects"},
    {"checks", "Run the checks"},
    {"report", "Write the report"},
    {"publish", "Publish to Discord"}
  ]

  def step_name("dry-run"), do: "Dry run of the publication"
  def step_name(key), do: @review_steps |> List.keyfind(key, 0) |> elem(1)

  def queue, do: Server.queue()
  def remove(number), do: Server.remove(number)

  def subscribe, do: Phoenix.PubSub.subscribe(Koba.PubSub, @topic)

  def reviews, do: Workspace.config()["tasks"]
  def all, do: reviews() ++ @reads
  def find(id), do: Enum.find(all(), &(&1["id"] == id))

  def read?(task), do: is_map_key(task, "process")
  def steps(task), do: if(read?(task), do: task["steps"], else: @review_steps)

  def about(%{"about" => about}), do: about

  def about(task) do
    projects =
      if task["projects"] == "open",
        do: "each project that is not finished",
        else: "each active project"

    checks =
      case task["checks"] do
        [] -> "It runs no checks."
        ["checks"] -> "It runs the checks that each repository defines."
        names -> "It runs #{Enum.join(names, ", ")} where a repository has it."
      end

    "Reviews #{projects} in Linear. #{checks} #{task["model"]} writes the report."
  end

  @doc "The code of a step of Koba, as text, or nil when a step has no code yet."
  def code(task, key) do
    case {read?(task), key} do
      {true, _} ->
        nil

      {_, "projects"} ->
        Koba.Linear.Client.review_queries()

      {_, "checks"} ->
        Checks.code()

      {_, "report"} ->
        Writer.code(task["model"], task["prompt"])

      {_, "publish"} ->
        "POST /v1/messages of Oshaberi, after you confirm:\n\n" <>
          Publisher.text("<task>", "<project>", "<report>")
    end
  end

  @sources %{
    "tickets" => "observer/poller.ex",
    "pulls" => "pulls.ex",
    "file" => "config.ex",
    "repositories" => "workspace.ex",
    "leftovers" => "cleanup.ex",
    "tasks" => "tasks/catalog.ex",
    "checkpoints" => "sessions.ex",
    "titles" => "sessions.ex",
    "projects" => "tasks/review.ex",
    "checks" => "tasks/checks.ex",
    "report" => "tasks/writer.ex",
    "publish" => "tasks/publisher.ex"
  }

  @doc "The file of Koba that does the step."
  def source(key), do: "lib/koba/" <> Map.fetch!(@sources, key)

  @doc "The time between two regular reads, in milliseconds."
  def read_interval, do: :timer.minutes(@read_minutes)

  def schedule_text(%{"minutes" => minutes}), do: "Every #{minutes} minutes"
  def schedule_text(task), do: Schedule.text(task["schedule"])

  @doc "The next time in UTC, or nil."
  def next(task, last_run, paused?, now \\ DateTime.utc_now(:second))
  def next(_task, _last_run, true, _now), do: nil
  def next(%{"minutes" => _}, nil, _paused, _now), do: nil

  def next(%{"minutes" => minutes}, last_run, _paused, _now),
    do: DateTime.add(last_run.finished_at || last_run.started_at, minutes, :minute)

  def next(task, _last_run, _paused, now),
    do: task["schedule"] |> Schedule.next(Schedule.to_local(now)) |> Schedule.to_utc()

  @doc "Each task with its last run and its next time."
  def overview do
    paused = Repo.all(from s in Setting, where: s.paused, select: s.task_id)

    runs =
      Repo.all(
        from r in Run,
          distinct: r.task_id,
          order_by: [asc: r.task_id, desc: r.id],
          preload: :items
      )
      |> Map.new(&{&1.task_id, &1})

    for task <- all() do
      run = runs[task["id"]]
      paused? = task["id"] in paused
      %{task: task, run: run, paused?: paused?, next: next(task, run, paused?)}
    end
  end

  @doc "The last runs without their projects, and the count of all runs."
  def history(task_id, limit) do
    query = from r in Run, where: r.task_id == ^task_id
    runs = Repo.all(from r in query, order_by: [desc: r.id], limit: ^limit)
    {runs, Repo.aggregate(query, :count)}
  end

  def get_run(task_id, id),
    do: Repo.one(from r in Run, where: r.id == ^id and r.task_id == ^task_id, preload: :items)

  @doc """
  The checks of a task over its last 20 runs: the last result, the usual time, and the
  failures. The slowest one is first.
  """
  def check_metrics(task_id) do
    last =
      from r in Run, where: r.task_id == ^task_id, order_by: [desc: r.id], limit: 20, select: r.id

    Repo.all(
      from s in Span,
        where: s.kind == "check" and s.run_id in subquery(last) and s.state in ["done", "failed"],
        order_by: s.id,
        select: struct(s, [:subject, :state, :started_at, :finished_at])
    )
    |> Enum.group_by(& &1.subject)
    |> Enum.map(fn {subject, spans} ->
      %{
        subject: subject,
        state: List.last(spans).state,
        last: Trace.seconds(List.last(spans)),
        usual: spans |> Enum.map(&Trace.seconds/1) |> Koba.Tasks.Watch.median(),
        count: length(spans),
        failed: Enum.count(spans, &(&1.state == "failed"))
      }
    end)
    |> Enum.sort_by(&(-&1.last))
  end

  def time_text(seconds) when seconds < 10, do: "#{Float.round(seconds / 1, 1)} s"
  def time_text(seconds) when seconds < 60, do: "#{round(seconds)} s"

  def time_text(seconds) do
    seconds = round(seconds)

    if seconds < 3600,
      do: "#{div(seconds, 60)} min #{rem(seconds, 60)} s",
      else: "#{div(seconds, 3600)} h #{div(rem(seconds, 3600), 60)} min"
  end

  @doc "A time on the clock of this computer."
  def clock(time), do: time |> Schedule.to_local() |> Calendar.strftime("%a %Y-%m-%d %H:%M")

  @doc "Starts a task by hand."
  def start(task) do
    if read?(task) do
      case Process.whereis(task["process"]) do
        nil -> {:error, "The reads of Koba are not on"}
        pid -> send(pid, :run_now) && {:ok, :started}
      end
    else
      Server.start(task)
    end
  end

  def stop(run_id), do: Server.stop(run_id)

  @doc "Runs one step by hand, for some projects of a run that ended."
  def start_step(task, run, key, items) when key in ["checks", "report", "publish", "dry-run"],
    do: Server.start_step(task, run, key, Enum.map(items, & &1.id))

  @doc "Opens a run that ended. Its first end stays, so that the metrics stay."
  def reopen(task_id, run_id) do
    case get_run(task_id, run_id) do
      %{state: state} = run when state != "running" ->
        run = run |> Ecto.Changeset.change(state: "running", error: nil) |> Repo.update!()
        broadcast(task_id)
        run

      _ ->
        nil
    end
  end

  @doc "Marks a step that a person started, with the state that it had."
  def by_hand(item, key) do
    old = item.steps[key] || %{}
    # The error or the text of before does not belong to the new try.
    now = DateTime.to_iso8601(DateTime.utc_now(:second))
    before = old["state"] || "skipped"

    step =
      Map.merge(old, %{"state" => "waiting", "text" => nil, "by_hand" => now, "before" => before})

    item |> Ecto.Changeset.change(steps: Map.put(item.steps, key, step)) |> Repo.update!()
  end

  @doc "The projects that the button of a step runs: those that did not do it, or else all."
  def left(run, key) do
    items = Enum.filter(run.items, &can_run?(&1, key))
    left = Enum.reject(items, &(item_state(&1, key, run) in ["done", "problem"]))
    if left == [] and key != "publish", do: items, else: left
  end

  @doc "A project can publish a report one time."
  def can_run?(item, "publish"),
    do:
      item.report != nil and
        get_in(item.steps, ["publish", "state"]) not in ~w(done waiting running)

  def can_run?(item, key),
    do:
      key in ["checks", "report"] and
        get_in(item.steps, [key, "state"]) not in ~w(waiting running)

  def paused?(task_id),
    do: Repo.exists?(from s in Setting, where: s.task_id == ^task_id and s.paused)

  @doc "A time that passes during the pause does not run later."
  def pause(task, paused?) do
    now = DateTime.utc_now(:second)
    setting(task, now)

    Repo.update_all(from(s in Setting, where: s.task_id == ^task["id"]),
      set: [paused: paused?, since: now]
    )

    broadcast(task["id"])
  end

  @doc "The setting of a review. A new or changed schedule applies from now."
  def setting(task, now) do
    schedule = task["schedule"]

    case Repo.get(Setting, task["id"]) do
      %{schedule: ^schedule} = setting ->
        setting

      old ->
        (old || %Setting{task_id: task["id"]})
        |> Ecto.Changeset.change(schedule: schedule, since: now)
        |> Repo.insert_or_update!()
    end
  end

  def slot_done?(task_id, slot),
    do: Repo.exists?(from r in Run, where: r.task_id == ^task_id and r.slot >= ^slot)

  @doc "Closes the open runs of a read. It has one process, so an open run is one that broke."
  def close_broken(task_id) do
    for id <-
          Repo.all(
            from r in Run, where: r.task_id == ^task_id and r.state == "running", select: r.id
          ),
        do: close(id, "interrupted")
  end

  @doc "Opens a run."
  def open(task_id, trigger, slot \\ nil) do
    run =
      Repo.insert!(%Run{
        task_id: task_id,
        trigger: trigger,
        slot: slot,
        state: "running",
        started_at: DateTime.utc_now(:second)
      })

    broadcast(task_id)
    run
  end

  @doc "Closes a run that is open. A step that is open gets the same state."
  def close(run_id, state, error \\ nil) do
    now = DateTime.utc_now(:second)
    run = Run |> Repo.get!(run_id) |> Repo.preload(:items)

    if run.state == "running" do
      for item <- run.items,
          do:
            item |> Ecto.Changeset.change(steps: close_steps(item.steps, state)) |> Repo.update!()

      Trace.close(run_id, state)

      run
      |> Ecto.Changeset.change(
        state: state,
        error: error,
        steps: close_steps(run.steps, state),
        finished_at: run.finished_at || now,
        judged: false
      )
      |> Repo.update!()

      broadcast(run.task_id)
    end

    :ok
  end

  defp close_steps(steps, state) do
    Map.new(steps, fn
      {key, %{"state" => open} = step} when open in ["running", "waiting"] ->
        {key, mark(step, state)}

      other ->
        other
    end)
  end

  def interrupt_open_runs do
    for id <- Repo.all(from r in Run, where: r.state == "running", select: r.id),
        do: close(id, "interrupted")

    :ok
  end

  @doc "Saves the state of one step of a run or of an item, and more changes."
  def step(record, key, state, text \\ nil, changes \\ []),
    do: step(record, key, state, text, %{}, changes)

  def step(record, key, state, text, more, changes) do
    step =
      record.steps[key]
      |> Kernel.||(%{})
      |> Map.delete("preview")
      |> mark(state)
      |> Map.put("text", text)
      |> Map.merge(more)

    record =
      record
      |> Ecto.Changeset.change([{:steps, Map.put(record.steps, key, step)} | changes])
      |> Repo.update!()

    broadcast(:step)
    record
  end

  defp mark(step, state) do
    now = DateTime.to_iso8601(DateTime.utc_now(:second))

    if state == "running",
      do: Map.merge(step, %{"state" => state, "started_at" => now}),
      else: Map.merge(step, %{"state" => state, "finished_at" => now})
  end

  def add_items(run, projects) do
    for project <- projects,
        do: Repo.insert!(%Item{run_id: run.id, name: project["name"], url: project["url"]})
  end

  @doc """
  Does the steps of a read and saves them as a run. Each step gives `:ok`, a text, or an
  error, and an error does not stop the next step.
  """
  def record(task_id, trigger, steps) do
    close_broken(task_id)
    run = open(task_id, trigger)
    names = Map.new(steps(find(task_id)))
    Trace.attach(run)

    try do
      run =
        Enum.reduce(steps, run, fn {key, work}, run ->
          run = step(run, key, "running")

          case Trace.span("step", names[key], fn _ -> outcome(work.()) end) do
            {:ok, text} -> step(run, key, "done", text)
            {:error, reason} -> step(run, key, "failed", message(reason))
            _ -> step(run, key, "done")
          end
        end)

      failed? = Enum.any?(run.steps, fn {_, step} -> step["state"] == "failed" end)
      close(run.id, if(failed?, do: "failed", else: "done"))
    rescue
      error ->
        close(run.id, "failed", "Koba had an error in this run")
        reraise error, __STACKTRACE__
    after
      Trace.attach(nil)
    end
  end

  defp outcome({:ok, text} = value), do: {value, log: text}
  defp outcome({:error, reason} = value), do: {value, state: "failed", log: message(reason)}
  defp outcome(value), do: {value, []}

  def message(text) when is_binary(text), do: text
  def message(:no_linear_key), do: "There is no Linear key"
  def message(reason), do: reason |> inspect() |> String.slice(0, 300)

  @doc """
  The steps of a run for the page: the key, the name, the state, a text, and the counts of
  the projects. The last three steps of a review get their state from the projects.
  """
  def progress(task, run) do
    for {key, name} <- steps(task) do
      own = run && run.steps[key]
      items = if run && !read?(task) && key != "projects", do: run.items, else: []
      states = Enum.map(items, &item_state(&1, key, run))

      Map.merge(
        %{
          key: key,
          name: name,
          total: length(items),
          finished: Enum.count(states, &finished?/1),
          by_hand:
            Enum.count(items, &(&1.steps[key]["by_hand"] && &1.steps[key]["state"] != "tried"))
        },
        cond do
          own -> %{state: own["state"], text: own["text"]}
          items == [] -> %{state: if(run, do: empty(run), else: "waiting"), text: nil}
          true -> %{state: together(states), text: nil}
        end
      )
    end
  end

  @doc "A step that did not start waits only while its run is open."
  def item_state(item, key, run), do: get_in(item.steps, [key, "state"]) || empty(run)

  defp empty(%{state: "running"}), do: "waiting"
  defp empty(_), do: "skipped"

  defp finished?(state), do: state not in ["waiting", "running"]

  defp together(states) do
    cond do
      "running" in states -> "running"
      stopped = Enum.find(~w(stopped interrupted), &(&1 in states)) -> stopped
      "waiting" in states -> "waiting"
      true -> Enum.find(~w(failed problem done tried), "skipped", &(&1 in states))
    end
  end

  @doc false
  def broadcast(what), do: Phoenix.PubSub.broadcast(Koba.PubSub, @topic, {:task_changed, what})
end
