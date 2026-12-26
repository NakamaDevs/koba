defmodule Koba.Repo.Migrations.AddPartsToPlanItems do
  use Ecto.Migration

  def change do
    alter table(:plan_items) do
      add :parts, {:array, :text}, null: false, default: []
      # The parts that the text of the draft is for.
      add :written_for, {:array, :text}, null: false, default: []
    end
  end
end
