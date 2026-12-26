defmodule Koba.Work.Decision do
  @moduledoc "A choice that an agent made by itself in a step, with its reason."
  use Ecto.Schema

  schema "work_decisions" do
    belongs_to :run, Koba.Work.Run, type: :binary_id
    belongs_to :attempt, Koba.Work.Attempt, type: :binary_id
    field :text, :string
    field :reason, :string
    field :options, {:array, :string}, default: []
    field :evidence, {:array, :string}, default: []
    field :state, :string, default: "open"
  end
end
