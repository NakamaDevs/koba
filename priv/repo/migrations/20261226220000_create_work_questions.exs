defmodule Koba.Repo.Migrations.CreateWorkQuestions do
  use Ecto.Migration

  def change do
    create table(:work_questions) do
      add :run_id, references(:work_runs, type: :binary_id, on_delete: :delete_all), null: false
      add :repository, :text, null: false
      add :number, :text, null: false
      add :step, :integer
      # The line in the events of the run, and the place in this call of `ask`.
      add :line, :integer, null: false
      add :position, :integer, null: false
      add :parts, :map, null: false
      add :state, :text, null: false, default: "open"
      add :selected, :text
      add :answer, :text
      add :closed_by, :text
      add :asked_at, :utc_datetime, null: false
      add :closed_at, :utc_datetime
    end

    # Two reads can see the same line at the same time.
    create unique_index(:work_questions, [:run_id, :line, :position])
    create index(:work_questions, ["lower(repository)", :number])
    create index(:work_questions, [:run_id], where: "state = 'open'", name: :work_questions_open)
  end
end
