defmodule Koba.Repo.Migrations.CreatePullReads do
  use Ecto.Migration

  def change do
    create table(:pull_reads, primary_key: false) do
      add :repository, :text, primary_key: true
      add :read_at, :utc_datetime, null: false
      add :pulls, {:array, :map}, null: false
    end
  end
end
