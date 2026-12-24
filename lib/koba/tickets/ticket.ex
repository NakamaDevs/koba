defmodule Koba.Tickets.Ticket do
  @moduledoc "An issue with its last finding."
  @enforce_keys [:number, :title, :url, :finding]
  defstruct [:number, :title, :url, :finding]
  @type t :: %__MODULE__{}
end
