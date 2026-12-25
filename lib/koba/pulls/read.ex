defmodule Koba.Pulls.Read do
  @moduledoc "The last good read of the pull requests of one repository."
  use Ecto.Schema

  @primary_key {:repository, :string, autogenerate: false}
  schema "pull_reads" do
    field :read_at, :utc_datetime
    field :pulls, {:array, :map}
  end
end
