defmodule Koba.Repo.Migrations.CreateWork do
  use Ecto.Migration

  def change do
    create table(:work_runs, primary_key: false) do
      # Also the ID of the conversation of the agent.
      add :id, :binary_id, primary_key: true
      add :repository, :text, null: false
      add :number, :text, null: false
      add :title, :text, null: false
      add :place, :text, null: false
      add :server, :text
      add :session, :text
      add :block, :text
      add :clone, :text, null: false
      add :folder, :text, null: false
      add :branch, :text, null: false
      add :prompt, :text, null: false, default: ""
      add :may_push, :boolean, null: false, default: false
      add :state, :text, null: false
      add :step, :integer
      add :step_text, :text
      add :message, :text
      add :events, {:array, :map}, null: false, default: []
      add :seen, :integer, null: false, default: 0
      add :cost, :float, null: false, default: 0.0
      add :started_at, :utc_datetime, null: false
      add :changed_at, :utc_datetime, null: false
      add :finished_at, :utc_datetime
    end

    create index(:work_runs, [:repository, :number])

    # One active agent for each ticket.
    create unique_index(:work_runs, ["lower(repository)", :number],
             where: "finished_at IS NULL",
             name: :work_runs_active
           )

    create table(:work_settings) do
      add :place, :text, null: false, default: "headless"
      add :server, :text
      add :folders, :map, null: false, default: %{}
    end

    create table(:work_steps, primary_key: false) do
      # An empty name means all repositories.
      add :repository, :text, primary_key: true
      add :number, :integer, primary_key: true
      add :instructions, :text, null: false
      add :skipped, :boolean, null: false, default: false
    end
  end
end
