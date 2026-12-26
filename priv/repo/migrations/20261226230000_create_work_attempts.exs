defmodule Koba.Repo.Migrations.CreateWorkAttempts do
  use Ecto.Migration

  def change do
    # "single" is one conversation for all steps. Each run that exists is one.
    alter table(:work_runs) do
      add :mode, :text, null: false, default: "single"
      # The repository has no checks, so Koba asks before its first push.
      add :unchecked, :boolean, null: false, default: false
      # The last stop that a notification told.
      add :told, :text
    end

    create table(:work_attempts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :run_id, references(:work_runs, type: :binary_id, on_delete: :delete_all), null: false
      # The place in the run, because two fast steps can start in the same second.
      add :position, :integer, null: false
      add :step, :integer, null: false
      add :attempt, :integer, null: false
      add :kind, :text, null: false
      add :state, :text, null: false, default: "starting"
      add :window, :text
      add :block, :text
      add :prompt, :text, null: false, default: ""
      add :message, :text
      add :events, {:array, :map}, null: false, default: []
      add :seen, :integer, null: false, default: 0
      add :cost, :float, null: false, default: 0.0
      add :handoff, :map
      add :proof, :map
      # The owner went back, so no later step uses this attempt.
      add :old, :boolean, null: false, default: false
      add :reminded, :boolean, null: false, default: false
      # The watch of a step that does not end.
      add :watched_at, :utc_datetime
      add :watched, :integer, null: false, default: 0
      add :quiet, :integer, null: false, default: 0
      add :worked, :integer, null: false, default: 0
      add :limit, :integer
      add :resume_at, :utc_datetime
      add :told, :boolean, null: false, default: false
      add :unanswered_at, :utc_datetime
      add :started_at, :utc_datetime, null: false
      add :finished_at, :utc_datetime
    end

    # Two reads can see the same end of a step at the same time.
    create unique_index(:work_attempts, [:run_id, :step, :attempt])
    create unique_index(:work_attempts, [:run_id, :position])

    create table(:work_decisions) do
      add :run_id, references(:work_runs, type: :binary_id, on_delete: :delete_all), null: false

      add :attempt_id, references(:work_attempts, type: :binary_id, on_delete: :delete_all),
        null: false

      add :text, :text, null: false
      add :reason, :text, null: false
      add :options, {:array, :text}, null: false, default: []
      add :evidence, {:array, :text}, null: false, default: []
      add :state, :text, null: false, default: "open"
    end

    create index(:work_decisions, [:run_id])

    # The questions of K21 stay as they are. A question of a step also has these.
    alter table(:work_questions) do
      add :attempt_id, references(:work_attempts, type: :binary_id, on_delete: :delete_all)
      add :reason, :text
      add :needed_step, :integer
    end
  end
end
