defmodule Koba.Repo.Migrations.CreateCleanupReads do
  use Ecto.Migration

  def change do
    create table(:cleanup_reads, primary_key: false) do
      add :id, :integer, primary_key: true
      add :disk, :map, null: false
      add :read_at, :utc_datetime
      add :closed, :map, null: false
    end
  end
end
