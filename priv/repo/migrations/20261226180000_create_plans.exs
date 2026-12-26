defmodule Koba.Repo.Migrations.CreatePlans do
  use Ecto.Migration

  def change do
    create table(:plans) do
      add :repository, :text, null: false
      add :prompt, :text, null: false
      add :state, :text, null: false
      add :message, :text
      add :cost, :float, null: false, default: 0.0
      add :created_at, :utc_datetime, null: false
    end

    create index(:plans, ["lower(repository)"])

    create table(:plan_items) do
      add :plan_id, references(:plans, on_delete: :delete_all), null: false
      add :position, :integer, null: false
      add :title, :text, null: false
      add :spec, :text, null: false
      add :plan, :text, null: false
      add :state, :text, null: false, default: "draft"
      add :error, :text
      add :target, :text
      # What the tracker gives: its own ID, the number, and the address.
      add :tracker_id, :text
      add :number, :text
      add :url, :text
    end

    create index(:plan_items, [:plan_id])
  end
end
