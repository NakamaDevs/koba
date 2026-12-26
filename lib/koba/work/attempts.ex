defmodule Koba.Work.Attempts do
  @moduledoc "Keeps the attempts of the steps of a run."

  import Ecto.Query, only: [from: 2]

  alias Koba.Repo
  alias Koba.Work.Attempt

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

  @doc "The owner goes back to this step, so its attempts and the later ones do not count."
  def go_back(run, step) do
    Repo.update_all(from(a in Attempt, where: a.run_id == ^run.id and a.step >= ^step),
      set: [old: true]
    )

    :ok
  end
end
