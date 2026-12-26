defmodule Koba.Work.Attempt do
  @moduledoc """
  One try of one step. See `docs/specs/k23-steps-to-the-end.md`. The ID of a Claude attempt is
  also the ID of its conversation.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "work_attempts" do
    belongs_to :run, Koba.Work.Run, type: :binary_id
    # The place in the run, from 1.
    field :position, :integer
    field :step, :integer
    field :attempt, :integer
    # "program", "claude", "fix" for the correction of a program, or "owner"
    field :kind, :string

    # "starting", "working", "waits" for another person, "done", "nothing_to_do", "changes_needed",
    # "failed", "returned" when the evidence is not complete, "base" when the branch needs the
    # newest base, "handed_over" when Claude must do the step of a program, "not_needed", or "stopped"
    field :state, :string, default: "starting"
    field :window, :string
    field :block, :string
    field :prompt, :string, default: ""
    field :message, :string
    field :events, {:array, :map}, default: []
    field :seen, :integer, default: 0
    field :cost, :float, default: 0.0
    field :handoff, :map
    field :proof, :map
    field :old, :boolean, default: false
    # Koba asks one time for a handoff that is missing.
    field :reminded, :boolean, default: false
    field :started_at, :utc_datetime
    field :finished_at, :utc_datetime
  end
end
