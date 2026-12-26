defmodule Koba.Repo.Migrations.AddPartsToWorkRuns do
  use Ecto.Migration

  def change do
    alter table(:work_runs) do
      add :parts, {:array, :text}, null: false, default: []
    end
  end
end
