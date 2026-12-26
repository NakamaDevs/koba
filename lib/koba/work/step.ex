defmodule Koba.Work.Step do
  @moduledoc "The instructions of the owner for a step. An empty repository means all."
  use Ecto.Schema

  @primary_key false
  schema "work_steps" do
    field :repository, :string, primary_key: true
    field :number, :integer, primary_key: true
    field :instructions, :string
    field :skipped, :boolean, default: false
  end
end
