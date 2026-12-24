defmodule Koba.Tickets.Finding do
  @moduledoc """
  The state of a ticket and the evidence for it.

  `since` is the date of the evidence, not the date of the read.
  """

  @states [:new, :waiting_answer, :building, :releasing, :accepting, :unknown]

  @type t :: %__MODULE__{}

  @enforce_keys [:state, :rule]
  defstruct [
    :state,
    :rule,
    :quote,
    :source_url,
    :since,
    :waiting_for,
    missing_releases: []
  ]

  def states, do: @states
end
