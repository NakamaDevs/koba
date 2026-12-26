defmodule Koba.Sessions.Repository do
  @moduledoc """
  A repository, and what the last read of its clone said. `entire` is false for a clone without a
  sign of Entire. Koba keeps this row only for `state`, so that it does not look there again.
  """
  use Ecto.Schema

  @primary_key {:repository, :string, autogenerate: false}
  schema "session_repositories" do
    field :entire, :boolean, default: true
    # From `Koba.Sessions.Checkpoint.state/2`
    field :state, :string
    # The last good read
    field :read_at, :utc_datetime
    field :legacy, :boolean, default: false
    field :fetch, :string
    # The IDs that a commit names, and that are not on this computer
    field :absent, {:array, :string}, default: []
    # The kind of the error of the last read
    field :error, :string
  end
end
