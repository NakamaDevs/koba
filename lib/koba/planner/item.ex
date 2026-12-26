defmodule Koba.Planner.Item do
  @moduledoc "One backlog item. It is a draft until the owner adds it to a tracker."
  use Ecto.Schema

  schema "plan_items" do
    belongs_to :plan, Koba.Planner.Plan
    field :position, :integer
    field :title, :string
    field :spec, :string
    field :plan_text, :string, source: :plan
    # "draft", "writes", "unsure", "backlog", or "todo"
    field :state, :string, default: "draft"
    field :error, :string
    field :target, :string
    field :tracker_id, :string
    field :number, :string
    field :url, :string
  end
end
