defmodule Koba.Planner.Plan do
  @moduledoc "An idea of the owner for a repository, and the drafts that the model made from it."
  use Ecto.Schema

  schema "plans" do
    field :repository, :string
    field :prompt, :string
    # "works", "ready", or "failed"
    field :state, :string, default: "works"
    field :message, :string
    field :cost, :float, default: 0.0
    field :created_at, :utc_datetime
    has_many :items, Koba.Planner.Item, preload_order: [asc: :position, asc: :id]
  end
end
