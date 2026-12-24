defmodule Koba.Workspace.Read do
  @moduledoc "The last good read of the disk and the last good read of GitHub."
  use Ecto.Schema

  @primary_key {:id, :integer, autogenerate: false}
  schema "workspace_reads" do
    field :local, :map, default: %{"repositories" => [], "tickets" => %{}}
    field :local_read_at, :utc_datetime
    field :github, :map, default: %{"repositories" => []}
    field :github_read_at, :utc_datetime
    field :config, :map
    field :config_error, :string
  end
end
