defmodule Koba.Work.Attempts do
  @moduledoc "Keeps the attempts of the steps of a run."

  import Ecto.Query, only: [from: 2]

  alias Koba.Repo
  alias Koba.Work.Attempt

  @open ~w(starting working waits)
  @ended_well ~w(done nothing_to_do changes_needed not_needed)

  @doc "The attempt that did not end, or nil. A run has at most one."
  def open(attempts), do: Enum.find(attempts, &(&1.state in @open))

  def open?(attempt), do: attempt.state in @open

  @doc "The attempts of a run, in the order of their start."
  def list(run),
    do: Repo.all(from(a in Attempt, where: a.run_id == ^run.id, order_by: a.position))

  @doc """
  Starts the next attempt of a step, after the attempts that the caller knows. When another process
  started one first, this gives `{:error, :exists}`.
  """
  def start(run, attempts, step, kind, fields \\ []) do
    %Attempt{
      run_id: run.id,
      position: length(attempts) + 1,
      step: step,
      attempt: Enum.count(attempts, &(&1.step == step)) + 1,
      kind: kind,
      started_at: DateTime.utc_now(:second)
    }
    |> Ecto.Changeset.change(fields)
    |> Ecto.Changeset.unique_constraint([:run_id, :step, :attempt])
    |> Ecto.Changeset.unique_constraint([:run_id, :position])
    |> Repo.insert()
    |> case do
      {:ok, attempt} -> {:ok, attempt}
      {:error, _} -> {:error, :exists}
    end
  end

  def update(attempt, changes),
    do: attempt |> Ecto.Changeset.change(changes) |> Repo.update!()

  @doc "The newest attempt of each step that counts, by step."
  def valid(attempts) do
    for attempt <- Enum.sort_by(attempts, & &1.attempt),
        not attempt.old,
        into: %{},
        do: {attempt.step, attempt}
  end

  @doc """
  The handoff of the newest attempt that counts, by step. A failed attempt and a correction of a
  program are not the result of their step.
  """
  def handoffs(attempts) do
    attempts
    |> Enum.filter(&(&1.handoff && &1.kind != "fix" && &1.state in @ended_well))
    |> valid()
    |> Map.new(fn {step, attempt} -> {step, attempt.handoff} end)
  end

  @doc "The name of the tab: the number and the name of the step, and which try it is."
  def label(attempts, attempt) do
    name = Koba.Tickets.Progress.steps() |> List.keyfind(attempt.step, 0) |> elem(1)
    name = "#{attempt.step |> to_string() |> String.pad_leading(2, "0")} #{name}"
    fix? = attempt.kind == "fix"

    count =
      Enum.count(
        attempts,
        &(&1.step == attempt.step and &1.position <= attempt.position and
            &1.kind == "fix" == fix?)
      )

    cond do
      fix? -> "#{name}, fix #{count}"
      count > 1 -> "#{name} (#{count})"
      true -> name
    end
  end

  @doc "The owner goes back to this step, so its attempts and the later ones do not count."
  def go_back(run, step) do
    Repo.update_all(from(a in Attempt, where: a.run_id == ^run.id and a.step >= ^step),
      set: [old: true]
    )

    :ok
  end
end
