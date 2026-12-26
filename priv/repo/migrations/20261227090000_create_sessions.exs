defmodule Koba.Repo.Migrations.CreateSessions do
  use Ecto.Migration

  # Only new tables: another Koba can work on this database during the migration.
  def change do
    create table(:session_repositories, primary_key: false) do
      add :repository, :text, primary_key: true
      add :entire, :boolean, null: false, default: true
      add :state, :text
      add :read_at, :utc_datetime
      add :legacy, :boolean, null: false, default: false
      add :fetch, :text
      add :absent, {:array, :text}, null: false, default: []
      add :error, :text
    end

    create table(:agent_sessions) do
      add :repository, reference(), null: false
      add :session, :text, null: false
      add :agent, :text
      add :model, :text
      add :branch, :text
      add :started_at, :utc_datetime_usec
      add :last_at, :utc_datetime_usec
      add :checkpoints, :integer, null: false, default: 0
      add :tokens, :map
      add :sha, :text

      add :title, :text
      add :counts, :map
      add :problem, :text
      add :read_sha, :text
      add :read_version, :integer
    end

    create unique_index(:agent_sessions, [:repository, :session])
    create index(:agent_sessions, [:last_at, :id])

    create table(:session_checkpoints) do
      add :repository, reference(), null: false
      add :session_id, references(:agent_sessions, on_delete: :delete_all)
      add :checkpoint, :text, null: false
      add :sha, :text, null: false
      add :version, :integer, null: false
      add :problems, {:array, :text}, null: false, default: []
      add :agent, :text
      add :model, :text
      add :branch, :text
      add :time, :utc_datetime_usec
      add :start, :bigint
      add :tokens, :map
      add :files, {:array, :text}, null: false, default: []
      add :transcript, :text
      add :compact, :text
    end

    create index(:session_checkpoints, [:repository, :checkpoint])
    create index(:session_checkpoints, [:session_id])

    create table(:session_commits, primary_key: false) do
      add :repository, reference(), primary_key: true
      add :sha, :text, primary_key: true
      add :time, :utc_datetime, null: false
      add :checkpoints, {:array, :text}, null: false
      add :tickets, {:array, :text}, null: false
    end
  end

  defp reference,
    do:
      references(:session_repositories,
        column: :repository,
        type: :text,
        on_delete: :delete_all
      )
end
