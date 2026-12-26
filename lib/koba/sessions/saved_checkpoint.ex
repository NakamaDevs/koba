defmodule Koba.Sessions.SavedCheckpoint do
  @moduledoc """
  One session in one checkpoint. A checkpoint with a problem and without a session also has a
  row, so that Koba does not read it again each time.
  """
  use Ecto.Schema

  schema "session_checkpoints" do
    field :repository, :string
    field :session_id, :id
    field :checkpoint, :string
    field :sha, :string
    field :version, :integer
    field :problems, {:array, :string}, default: []
    field :agent, :string
    field :model, :string
    field :branch, :string
    field :time, :utc_datetime_usec
    field :start, :integer
    field :tokens, :map
    field :files, {:array, :string}, default: []
    field :transcript, :string
    field :compact, :string
  end
end
