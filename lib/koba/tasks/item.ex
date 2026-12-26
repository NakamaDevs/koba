defmodule Koba.Tasks.Item do
  @moduledoc "One project in a run."
  use Ecto.Schema

  schema "task_items" do
    belongs_to :run, Koba.Tasks.Run
    field :name, :string
    field :url, :string
    field :steps, :map, default: %{}
    field :checks, {:array, :map}, default: []
    field :report, :string
  end
end
