defmodule Koba.Tasks.Trace do
  @moduledoc """
  Writes the spans of a run. See `docs/specs/k14-telemetry.md`.

  The process that works has the run and the open span in its dictionary. Without a run,
  `span/4` only does the work.
  """

  import Ecto.Query, only: [from: 2]

  alias Koba.Repo
  alias Koba.Tasks.{Checks, Span}

  @key :koba_trace

  def context, do: Process.get(@key)

  @doc "Continues the trace in this process: with a run, or with the context of another process."
  def attach(%{id: id}), do: attach({id, nil})
  def attach(context), do: Process.put(@key, context)

  @doc """
  Does the work in a new span and gives its value.

  The work gets a function that saves a longer log while it runs. It returns the value and
  the changes of the span: `:state`, `:log`, and `:attributes`. The state is `done` without one.
  """
  def span(kind, name, subject \\ nil, work) do
    case context() do
      nil ->
        work.(fn _log -> :ok end) |> elem(0)

      {run_id, parent_id} = context ->
        now = DateTime.utc_now()

        span =
          Repo.insert!(%Span{
            run_id: run_id,
            parent_id: parent_id,
            kind: kind,
            name: name,
            subject: subject,
            active_at: now,
            started_at: now
          })

        attach({run_id, span.id})
        Koba.Tasks.broadcast(:step)

        try do
          {value, changes} = work.(&save_log(span.id, &1))
          finish(span, changes)
          value
        rescue
          error ->
            finish(span, state: "failed", log: Exception.message(error))
            reraise error, __STACKTRACE__
        after
          attach(context)
        end
    end
  end

  defp finish(span, changes) do
    changes = if changes[:log], do: Keyword.update!(changes, :log, &Checks.clean/1), else: changes

    span
    |> Ecto.Changeset.change([state: "done", finished_at: DateTime.utc_now()] ++ changes)
    |> Repo.update!()

    Koba.Tasks.broadcast(:step)
  end

  defp save_log(id, log) do
    Repo.update_all(from(s in Span, where: s.id == ^id),
      set: [log: Checks.clean(log), active_at: DateTime.utc_now()]
    )

    Koba.Tasks.broadcast(:step)
  end

  @doc "The spans that are open when their run ends get the state of the run."
  def close(run_id, state) do
    state = if state == "done", do: "failed", else: state

    Repo.update_all(from(s in Span, where: s.run_id == ^run_id and is_nil(s.finished_at)),
      set: [state: state, finished_at: DateTime.utc_now()]
    )
  end

  @doc "The spans of a run without their logs, as `{depth, span}`, with each child below its parent."
  def tree(run_id) do
    fields = Span.__schema__(:fields) -- [:log]

    spans =
      Repo.all(
        from s in Span, where: s.run_id == ^run_id, order_by: s.id, select: struct(s, ^fields)
      )

    children = Enum.group_by(spans, & &1.parent_id)
    below(children, nil, 0)
  end

  defp below(children, parent, depth) do
    Enum.flat_map(children[parent] || [], &[{depth, &1} | below(children, &1.id, depth + 1)])
  end

  def log(id, run_id),
    do: Repo.one(from s in Span, where: s.id == ^id and s.run_id == ^run_id, select: s.log)

  def seconds(span, now \\ DateTime.utc_now()),
    do: DateTime.diff(span.finished_at || now, span.started_at, :millisecond) / 1000
end
