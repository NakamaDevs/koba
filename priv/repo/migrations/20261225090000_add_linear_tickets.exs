defmodule Koba.Repo.Migrations.AddLinearTickets do
  use Ecto.Migration

  # `repository_reads` is a cache: the next read writes all of it again.
  def up do
    execute "DELETE FROM repository_reads"

    alter table(:repository_reads) do
      remove :open_issues
      add :tickets, {:array, :map}, null: false
    end

    alter table(:workspace_reads) do
      add :config, :map
      add :config_error, :text
    end
  end

  def down do
    execute "DELETE FROM repository_reads"

    alter table(:repository_reads) do
      remove :tickets
      add :open_issues, {:array, :integer}, null: false
    end

    alter table(:workspace_reads) do
      remove :config
      remove :config_error
    end
  end
end
