defmodule Koba.Tasks.Review do
  @moduledoc """
  Reviews each active project: finds the projects, runs their checks, and lets a model
  write a report. Each project goes through its steps by itself.
  """

  alias Koba.{Config, Tasks, Workspace}
  alias Koba.Linear.Client
  alias Koba.Tasks.{Checks, Lanes, Publisher, Schedule, Trace, Writer}

  @closed ~w(completed canceled duplicate)

  @doc "`parts` replaces the outside world in tests: `:projects`, `:checks`, and `:write`."
  def run(run, task, parts \\ %{}) do
    parts = parts |> parts() |> once()
    Trace.attach(run)
    context = Trace.context()
    config = Workspace.config()
    since = DateTime.add(run.started_at, -Schedule.days(task["schedule"]), :day)
    run = Tasks.step(run, "projects", "running")

    found =
      Trace.span("read", "Read the projects from Linear", fn _ ->
        case parts.projects.(since, config) do
          {:error, reason} = error -> {error, state: "failed", log: Tasks.message(reason)}
          found -> {found, []}
        end
      end)

    case found do
      {:ok, projects, issues} ->
        projects = select(projects, issues, task)
        items = Tasks.add_items(run, projects)
        count = length(projects)
        text = if count == 1, do: "1 project", else: "#{count} projects"
        run = Tasks.step(run, "projects", "done", text)

        failed =
          Enum.zip(items, projects)
          |> Task.async_stream(
            fn {item, project} ->
              Trace.attach(context)

              Trace.span("project", project["name"], fn _ ->
                case review(item, project, issues, since, task, config, parts) do
                  :failed -> {:failed, state: "failed"}
                  result -> {result, []}
                end
              end)
            end,
            max_concurrency: at_a_time(),
            ordered: false,
            timeout: :infinity
          )
          |> Enum.count(&(&1 == {:ok, :failed}))

        if failed == 0,
          do: Tasks.close(run.id, "done"),
          else: Tasks.close(run.id, "failed", "#{failed} of #{count} projects have an error")

      {:error, reason} ->
        run = Tasks.step(run, "projects", "failed", Tasks.message(reason))
        Tasks.close(run.id, "failed", "Koba could not read the projects from Linear")
    end
  end

  # The lanes decide how much goes at the same time. Without them, the limit is here.
  defp at_a_time, do: if(Lanes.status(), do: 50, else: 2)

  defp parts(parts) do
    Map.merge(
      %{
        projects: &projects/2,
        checks: &Checks.run/4,
        write: &Writer.write/3,
        publish: &Publisher.publish/5
      },
      parts
    )
  end

  # Two projects can have the same repository. Its checks run one time in a run, and the copy
  # has one user at a time, also when two runs need it.
  defp once(parts) do
    {:ok, results} = Agent.start_link(fn -> %{} end)

    checks = fn repository, checks, since, progress ->
      Lanes.run({:copy, repository}, fn ->
        case Agent.get(results, & &1[repository]) do
          nil ->
            result = parts.checks.(repository, checks, since, progress)
            Agent.update(results, &Map.put(&1, repository, result))
            result

          result ->
            result
        end
      end)
    end

    %{parts | checks: checks}
  end

  @names %{"checks" => "Run the checks", "report" => "Write the report"}

  @doc "Runs one step by hand, for some projects of a run that ended."
  def run_step(run, task, key, item_ids, parts \\ %{})

  def run_step(run, task, "dry-run", item_ids, parts),
    do: run_step(run, task, "publish", item_ids, Map.put(parts, :dry?, true))

  def run_step(run, task, key, item_ids, parts) do
    parts = parts |> parts() |> once()
    Trace.attach(run)
    config = Workspace.config()
    since = DateTime.add(run.started_at, -Schedule.days(task["schedule"]), :day)

    items =
      for item <- run.items,
          item.id in item_ids,
          Tasks.can_run?(item, key),
          do: Tasks.by_hand(item, key)

    name = if parts[:dry?], do: "Dry run", else: "By hand"

    Trace.span("manual", "#{name}: #{@names[key] || "Publish to Discord"}", fn _ ->
      context = Trace.context()
      work = step_work(key, run, since, task, config, parts)

      items
      |> Task.async_stream(
        fn item ->
          Trace.attach(context)
          Trace.span("project", item.name, fn _ -> {:ok, outcome(work.(item))} end)
        end,
        max_concurrency: at_a_time(),
        ordered: false,
        timeout: :infinity
      )
      |> Stream.run()

      {:ok, []}
    end)

    items = Tasks.get_run(run.task_id, run.id).items

    failed =
      Enum.count(items, fn i -> Enum.any?(i.steps, &(elem(&1, 1)["state"] == "failed")) end)

    if failed == 0,
      do: Tasks.close(run.id, "done"),
      else: Tasks.close(run.id, "failed", "#{failed} of #{length(items)} projects have an error")
  end

  defp outcome({:dry, text}), do: [log: text]
  defp outcome(state), do: [state: state]

  # Gives a function that does the step for one project, and returns the state of its span.
  defp step_work("publish", run, _since, task, config, parts) do
    fn item ->
      result =
        Lanes.run("discord", fn ->
          item = Tasks.step(item, "publish", "running")
          parts.publish.(config, run.id, task["name"], item, dry?: parts[:dry?] == true)
        end)

      case result do
        {:ok, link} ->
          Tasks.step(item, "publish", "done", link)
          "done"

        {:dry, text} ->
          about = "#{String.length(text)} characters are ready. Koba sent nothing"
          Tasks.step(item, "publish", "tried", about, %{"preview" => text}, [])
          {:dry, text}

        {:error, message} ->
          Tasks.step(item, "publish", "failed", message)
          "failed"
      end
    end
  end

  defp step_work(key, _run, since, task, config, parts) do
    found = parts.projects.(since, config)

    fn item ->
      with {:ok, projects, issues} <- found,
           %{} = project <- Enum.find(projects, &(&1["url"] == item.url)) do
        issues = Enum.filter(issues, &(&1["project"]["id"] == project["id"]))

        case key do
          "checks" ->
            check(item, project, since, task, config, parts)
            "done"

          "report" ->
            {item, result} = write(item, project, issues, item.checks, since, task, parts)

            if result == :ok and Tasks.can_run?(item, "publish"),
              do: Tasks.step(item, "publish", "skipped", "Publish it by hand")

            if result == :ok, do: "done", else: "failed"
        end
      else
        nil ->
          Tasks.step(item, key, "failed", "Linear does not have this project any more")
          "failed"

        {:error, reason} ->
          Tasks.step(item, key, "failed", Tasks.message(reason))
          "failed"
      end
    end
  end

  defp projects(since, config) do
    options = [key: Client.key(config["linear"]["workspace"])]

    with {:ok, projects} <- Client.projects(options),
         {:ok, issues} <- Client.activity(since, options),
         do: {:ok, projects, Enum.map(issues, &Map.put(&1, "changed", changed?(&1, since)))}
  end

  defp changed?(issue, since) do
    {:ok, time, _} = DateTime.from_iso8601(issue["updatedAt"])
    DateTime.compare(time, since) == :gt
  end

  @doc "The projects that the task reviews, by name."
  def select(projects, issues, task) do
    changed = for %{"changed" => true} = issue <- issues, uniq: true, do: issue["project"]["id"]
    skipped = Enum.map(task["skip_projects"], &String.downcase/1)

    projects
    |> Enum.filter(fn project ->
      type = project["status"]["type"]

      type not in @closed and String.downcase(project["name"]) not in skipped and
        (task["projects"] == "open" or type == "started" or project["id"] in changed)
    end)
    |> Enum.sort_by(&String.downcase(&1["name"]))
  end

  # For example "checks:test (2 of 3)".
  defp now_at(%{"results" => results}) do
    index = Enum.find_index(results, &(&1["state"] in ["running", "waiting"])) || 0
    step = Enum.at(results, index)
    wait = if step["state"] == "waiting", do: ", waits for a place"
    "#{step["name"]} (#{index + 1} of #{length(results)})#{wait}"
  end

  # An error in one project does not stop the others.
  defp review(item, project, issues, since, task, config, parts) do
    issues = Enum.filter(issues, &(&1["project"]["id"] == project["id"]))
    {item, results, state} = check(item, project, since, task, config, parts)

    commits? = Enum.any?(results, &((&1["commits"] || []) != []))
    quiet? = !commits? and state != "problem" and !Enum.any?(issues, & &1["changed"])

    {item, result} =
      if task["only_changes"] and quiet? do
        {Tasks.step(item, "report", "skipped", "No change"), :ok}
      else
        write(item, project, issues, results, since, task, parts)
      end

    text = if item.report, do: "Publish it by hand", else: "There is no report"
    Tasks.step(item, "publish", "skipped", text)
    result
  end

  defp check(item, project, since, task, config, parts) do
    item = Tasks.step(item, "checks", "running")

    {item, results} =
      Enum.reduce(repositories(config, project), {item, []}, fn repository, {item, done} ->
        progress = fn result ->
          Tasks.step(item, "checks", "running", now_at(result), checks: done ++ [result])
        end

        result = parts.checks.(repository, task["checks"], since, progress)
        {item, done ++ [result]}
      end)

    {state, text} = summary(results)
    item = Tasks.step(item, "checks", state, text, checks: results)
    {item, results, state}
  end

  defp write(item, project, issues, results, since, task, parts) do
    data = %{
      project: project["name"],
      about: project["description"],
      status: project["status"]["name"],
      since: since,
      tickets:
        for issue <- Enum.take(issues, 60) do
          %{
            number: issue["identifier"],
            title: issue["title"],
            status: issue["state"]["name"],
            changed_in_period: issue["changed"]
          }
        end,
      repositories: results
    }

    {item, answer} =
      Lanes.run("model", fn ->
        item = Tasks.step(item, "report", "running")
        {item, parts.write.(task["model"], task["prompt"], data)}
      end)

    case answer do
      {:ok, text} -> {Tasks.step(item, "report", "done", nil, report: text), :ok}
      {:error, message} -> {Tasks.step(item, "report", "failed", message), :failed}
    end
  end

  defp repositories(config, project) do
    for entry <- config["repositories"],
        Enum.any?(
          Config.linear_projects(config, entry["repository"]),
          &(&1["id"] == project["id"])
        ),
        do: entry["repository"]
  end

  @doc "The state and the text of the step with the checks."
  def summary([]), do: {"skipped", "No repository"}

  def summary(repositories) do
    results = Enum.flat_map(repositories, &(&1["results"] || []))
    failed = Enum.count(results, &(&1["state"] == "failed"))
    errors = Enum.count(repositories, & &1["error"])

    cond do
      errors > 0 -> {"problem", "Koba could not check #{errors} of #{length(repositories)}"}
      failed > 0 -> {"problem", "#{failed} of #{length(results)} failed"}
      results == [] -> {"skipped", "It has none of these checks"}
      true -> {"done", "#{length(results)} passed"}
    end
  end
end
