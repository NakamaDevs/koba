defmodule Koba.Tasks.Setting do
  @moduledoc "What Koba knows about the schedule of a task: since when it applies, and if it is paused."
  use Ecto.Schema

  @primary_key {:task_id, :string, autogenerate: false}
  schema "task_settings" do
    field :schedule, :map
    field :since, :utc_datetime
    field :paused, :boolean, default: false
  end
end
