defmodule Koba.Repo.Migrations.CreateRepositoryReads do
  use Ecto.Migration

  def change do
    create table(:repository_reads, primary_key: false) do
      add :repository, :string, primary_key: true
      add :read_at, :utc_datetime, null: false
      add :open_issues, {:array, :integer}, null: false
    end
  end
end
