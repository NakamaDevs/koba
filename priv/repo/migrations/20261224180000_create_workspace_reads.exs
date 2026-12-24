defmodule Koba.Repo.Migrations.CreateWorkspaceReads do
  use Ecto.Migration

  def change do
    create table(:workspace_reads, primary_key: false) do
      add :id, :integer, primary_key: true
      add :local, :map, null: false
      add :local_read_at, :utc_datetime
      add :github, :map, null: false
      add :github_read_at, :utc_datetime
    end
  end
end
