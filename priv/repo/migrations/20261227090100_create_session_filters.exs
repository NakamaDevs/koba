defmodule Koba.Repo.Migrations.CreateSessionFilters do
  use Ecto.Migration

  # Only a new table: another Koba can work on this database during the migration.
  def change do
    create table(:session_filters, primary_key: false) do
      add :id, :integer, primary_key: true
      add :names, {:array, :text}, null: false
    end
  end
end
