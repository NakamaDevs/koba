defmodule Koba.Repo.Migrations.CreateRepositoryTasks do
  use Ecto.Migration

  def change do
    create table(:repository_tasks, primary_key: false) do
      add :repository, :text, primary_key: true
      add :commit, :text
      add :committed_at, :text
      add :tasks, {:array, :map}, null: false, default: []
      add :error, :text
    end
  end
end
