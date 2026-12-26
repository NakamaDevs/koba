defmodule Koba.Tasks.Span do
  @moduledoc """
  One piece of work in a run. `subject` is the same in each run of the same check, so that
  Koba can compare them. `active_at` is the time of the last output.
  """
  use Ecto.Schema

  schema "task_spans" do
    field :run_id, :integer
    field :parent_id, :integer
    field :kind, :string
    field :name, :string
    field :subject, :string
    field :state, :string, default: "running"
    field :attributes, :map, default: %{}
    field :log, :string
    field :active_at, :utc_datetime_usec
    field :started_at, :utc_datetime_usec
    field :finished_at, :utc_datetime_usec
  end
end
