defmodule Koba.Repo.Migrations.CreateTaskTelemetry do
  use Ecto.Migration

  def change do
    create table(:task_spans) do
      add :run_id, references(:task_runs, on_delete: :delete_all), null: false
      add :parent_id, references(:task_spans, on_delete: :delete_all)
      add :kind, :text, null: false
      add :name, :text, null: false
      add :subject, :text
      add :state, :text, null: false
      add :attributes, :map, null: false
      add :log, :text
      add :active_at, :utc_datetime_usec, null: false
      add :started_at, :utc_datetime_usec, null: false
      add :finished_at, :utc_datetime_usec
    end

    create index(:task_spans, [:run_id])
    create index(:task_spans, [:subject, :id], where: "subject IS NOT NULL")

    create table(:task_alerts) do
      add :task_id, :text, null: false
      add :run_id, references(:task_runs, on_delete: :nilify_all)
      add :kind, :text, null: false
      add :subject, :text, null: false
      add :text, :text, null: false
      add :created_at, :utc_datetime, null: false
      add :resolved_at, :utc_datetime
    end

    create unique_index(:task_alerts, [:task_id, :kind, :subject], where: "resolved_at IS NULL")

    # A run is judged one time, after its end. The old runs have nothing to say.
    alter table(:task_runs) do
      add :judged, :boolean, null: false, default: true
    end

    execute "ALTER TABLE task_runs ALTER COLUMN judged SET DEFAULT false",
            "ALTER TABLE task_runs ALTER COLUMN judged SET DEFAULT true"
  end
end
