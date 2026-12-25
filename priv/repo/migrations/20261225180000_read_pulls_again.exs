defmodule Koba.Repo.Migrations.ReadPullsAgain do
  use Ecto.Migration

  # These rows are a copy of what GitHub has. A merged pull request needs its merge
  # commit now, and Koba reads it again only when there is no last read.
  def up, do: execute("DELETE FROM pull_reads")
  def down, do: :ok
end
