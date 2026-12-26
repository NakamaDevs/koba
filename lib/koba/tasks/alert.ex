defmodule Koba.Tasks.Alert do
  @moduledoc "A warning about a task. It is open until `resolved_at`."
  use Ecto.Schema

  schema "task_alerts" do
    field :task_id, :string
    field :run_id, :integer
    field :kind, :string
    field :subject, :string
    field :text, :string
    field :created_at, :utc_datetime
    field :resolved_at, :utc_datetime
  end
end
