defmodule Koba.Repo.Migrations.ClearCachedReads do
  use Ecto.Migration

  # Both tables are caches of a read. Their data now has the repository of each
  # ticket, so the next read must write all of it.
  def up do
    execute "DELETE FROM cleanup_reads"

    execute "UPDATE workspace_reads SET local = '{\"repositories\": [], \"tickets\": {}}', local_read_at = NULL"
  end

  def down, do: :ok
end
