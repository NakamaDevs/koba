defmodule Koba.Observer.Read do
  @moduledoc "The last good read of a repository, and the issues that it had."
  use Ecto.Schema

  @primary_key {:repository, :string, autogenerate: false}
  schema "repository_reads" do
    field :read_at, :utc_datetime
    field :open_issues, {:array, :integer}
  end
end
