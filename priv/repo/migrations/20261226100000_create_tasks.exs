defmodule Koba.Repo.Migrations.CreateTasks do
  use Ecto.Migration

  def change do
    create table(:task_settings, primary_key: false) do
      add :task_id, :text, primary_key: true
      add :schedule, :map
      add :since, :utc_datetime, null: false
      add :paused, :boolean, null: false, default: false
    end

    create table(:task_runs) do
      add :task_id, :text, null: false
      add :trigger, :text, null: false
      add :slot, :utc_datetime
      add :state, :text, null: false
      add :steps, :map, null: false
      add :error, :text
      add :started_at, :utc_datetime, null: false
      add :finished_at, :utc_datetime
    end

    create index(:task_runs, [:task_id, :id])
    create unique_index(:task_runs, [:task_id, :slot], where: "slot IS NOT NULL")

    create table(:task_items) do
      add :run_id, references(:task_runs, on_delete: :delete_all), null: false
      add :name, :text, null: false
      add :url, :text
      add :steps, :map, null: false
      add :checks, {:array, :map}, null: false, default: []
      add :report, :text
    end

    create index(:task_items, [:run_id])
  end
end
