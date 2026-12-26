defmodule Koba.Sessions.Session do
  @moduledoc """
  An agent session in the index. The title is the only text of its transcript here.

  `sha` is the commit of its newest checkpoint, and that one has the transcript. `read_sha` and `read_version` say which transcript gave the title and the counts, and with
  which rules. `problem` is the kind of the error of that read.
  """
  use Ecto.Schema

  # An error of a page prints its state in the log, and the state has this struct.
  @derive {Inspect, except: [:title, :session]}
  schema "agent_sessions" do
    field :repository, :string
    field :session, :string
    field :agent, :string
    field :model, :string
    field :branch, :string
    field :started_at, :utc_datetime_usec
    field :last_at, :utc_datetime_usec
    field :checkpoints, :integer, default: 0
    field :tokens, :map
    field :sha, :string
    field :title, :string
    field :counts, :map
    field :problem, :string
    field :read_sha, :string
    field :read_version, :integer
  end
end
