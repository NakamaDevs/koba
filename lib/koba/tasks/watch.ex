defmodule Koba.Tasks.Watch do
  @moduledoc """
  Compares each run with the runs before it, and gives a warning when the work is slower,
  worse, or stuck. See `docs/specs/k14-telemetry.md`.
  """

  import Ecto.Query, only: [from: 2]

  alias Koba.{Repo, Tasks}
  alias Koba.Tasks.{Alert, Run, Span}

  @compared 20
  @enough 5
  @silent 10 * 60
  @grace 5 * 60

  def open_alerts,
    do: Repo.all(from a in Alert, where: is_nil(a.resolved_at), order_by: [desc: a.id])

  def dismiss(id) do
    resolve(from a in Alert, where: a.id == ^id)
    Tasks.broadcast(:alerts)
  end

  @doc """
  Judges the runs that ended, and looks for stuck work. Gives the new warnings.

  `awake` is the time since which this computer did not sleep.
  """
  def look(awake, now \\ DateTime.utc_now()) do
    runs = Repo.all(from r in Run, where: not r.judged and r.state != "running", order_by: r.id)

    judged =
      for run <- runs do
        new = judge(run)
        Repo.update_all(from(r in Run, where: r.id == ^run.id), set: [judged: true])
        new
      end

    new = List.flatten([judged, stuck_runs(awake, now), late_reads(awake, now)])
    if new != [] or runs != [], do: Tasks.broadcast(:alerts)
    new
  end

  defp judge(run) do
    # The run ended, so it is not stuck.
    resolve(from a in Alert, where: a.task_id == ^run.task_id and a.kind == "stuck")

    if run.state in ["done", "failed"] do
      name = name(run.task_id)
      judge_run(run, name) ++ Enum.flat_map(checks(run), &judge_check(&1, run))
    else
      []
    end
  end

  defp judge_run(run, name) do
    seconds = DateTime.diff(run.finished_at, run.started_at)
    failed? = run.state == "failed" and (review?(run) or failed_before?(run))

    [
      if(run.state == "done",
        do: check(run, "slower", "", slower(name, seconds, times(run)))
      ),
      if(run.state == "done" or failed?,
        do: check(run, "worse", "", failed? && "#{name} failed: #{run.error || "see its steps"}")
      )
    ]
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
  end

  defp judge_check(span, run) do
    before =
      Repo.all(
        from s in Span,
          where: s.subject == ^span.subject and s.id < ^span.id and s.state in ["done", "failed"],
          order_by: [desc: s.id],
          limit: @compared,
          select: struct(s, [:state, :started_at, :finished_at])
      )

    case span.state do
      "done" ->
        times = for %{state: "done"} = s <- before, do: Tasks.Trace.seconds(s)

        check(run, "worse", span.subject, nil) ++
          check(
            run,
            "slower",
            span.subject,
            slower(span.subject, Tasks.Trace.seconds(span), times)
          )

      "failed" ->
        if match?([%{state: "done"} | _], before),
          do:
            check(run, "worse", span.subject, "#{span.subject} passed before, and now it fails"),
          else: []

      _ ->
        []
    end
  end

  defp checks(run) do
    Repo.all(from s in Span, where: s.run_id == ^run.id and s.kind == "check", order_by: s.id)
  end

  @doc "The text of a warning when the time is much longer than usual, or nil."
  def slower(name, seconds, times) do
    usual = median(times)

    if length(times) >= @enough and seconds > 1.5 * usual and seconds - usual > 20,
      do: "#{name} took #{Tasks.time_text(seconds)}. It usually takes #{Tasks.time_text(usual)}"
  end

  def median([]), do: nil
  def median(times), do: times |> Enum.sort() |> Enum.at(div(length(times), 2))

  defp times(run) do
    Repo.all(
      from r in Run,
        where: r.task_id == ^run.task_id and r.id < ^run.id and r.state == "done",
        order_by: [desc: r.id],
        limit: @compared
    )
    |> Enum.map(&DateTime.diff(&1.finished_at, &1.started_at))
  end

  defp failed_before?(run) do
    last =
      Repo.one(
        from r in Run,
          where: r.task_id == ^run.task_id and r.id < ^run.id and r.state in ["done", "failed"],
          order_by: [desc: r.id],
          limit: 1,
          select: r.state
      )

    last == "failed"
  end

  defp stuck_runs(awake, now) do
    for run <- Repo.all(from r in Run, where: r.state == "running") do
      name = name(run.task_id)
      # A step that runs by hand in an old run has its own start.
      start = if run.finished_at, do: open_since(run) || now, else: run.started_at
      seconds = DateTime.diff(now, later(start, awake))
      usual = median(times(run))
      limit = max(3 * (usual || 20 * 60), 10 * 60)

      silent =
        for span <- Repo.all(from s in Span, where: s.run_id == ^run.id and is_nil(s.finished_at)),
            span.kind == "check",
            DateTime.diff(now, later(span.active_at, awake)) > @silent do
          check(run, "stuck", span.subject, "#{span.subject} wrote nothing for 10 minutes")
        end

      long =
        if seconds > limit,
          do: check(run, "stuck", "", "#{name} runs for #{Tasks.time_text(seconds)} now"),
          else: []

      [silent, long]
    end
  end

  defp open_since(run) do
    Repo.one(
      from s in Span,
        where: s.run_id == ^run.id and is_nil(s.finished_at),
        select: min(s.started_at)
    )
  end

  defp late_reads(awake, now) do
    for %{task: %{"minutes" => minutes} = task, run: %{finished_at: %DateTime{} = last} = run} <-
          Tasks.overview(),
        Process.whereis(task["process"]) != nil,
        DateTime.diff(now, later(last, awake)) > 3 * minutes * 60 + @grace do
      check(run, "stuck", "", "#{task["name"]} did not run since #{Tasks.clock(last)}")
    end
  end

  # Opens a warning, or closes the open one when there is no text. Gives the new warnings.
  defp check(run, kind, subject, text) when is_binary(text) do
    alert = %Alert{
      task_id: run.task_id,
      run_id: run.id,
      kind: kind,
      subject: subject,
      text: text,
      created_at: DateTime.utc_now(:second)
    }

    exists? =
      Repo.exists?(
        from a in Alert,
          where:
            a.task_id == ^run.task_id and a.kind == ^kind and a.subject == ^subject and
              is_nil(a.resolved_at)
      )

    if exists? or dismissed?(alert), do: [], else: [Repo.insert!(alert)]
  end

  defp check(run, kind, subject, _no_text) do
    resolve(
      from a in Alert,
        where: a.task_id == ^run.task_id and a.kind == ^kind and a.subject == ^subject
    )

    []
  end

  # A stuck run that the owner closed does not give its warning again.
  defp dismissed?(%{kind: "stuck"} = alert) do
    Repo.exists?(
      from a in Alert,
        where: a.run_id == ^alert.run_id and a.kind == "stuck" and a.subject == ^alert.subject
    )
  end

  defp dismissed?(_), do: false

  defp resolve(query) do
    Repo.update_all(from(a in query, where: is_nil(a.resolved_at)),
      set: [resolved_at: DateTime.utc_now(:second)]
    )
  end

  defp later(time, awake), do: if(DateTime.compare(time, awake) == :lt, do: awake, else: time)
  defp review?(run), do: !String.starts_with?(run.task_id, "read-")
  defp name(id), do: (Tasks.find(id) || %{"name" => id})["name"]
end
