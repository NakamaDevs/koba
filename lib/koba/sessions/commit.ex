defmodule Koba.Sessions.Commit do
  @moduledoc "A commit that names a checkpoint, with the tickets of its message. It has no text."
  use Ecto.Schema

  @primary_key false
  schema "session_commits" do
    field :repository, :string, primary_key: true
    field :sha, :string, primary_key: true
    field :time, :utc_datetime
    field :checkpoints, {:array, :string}
    field :tickets, {:array, :string}
  end
end
