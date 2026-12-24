defmodule Koba.Tickets.Issue do
  @moduledoc "One tracker issue, normalized. It has no tracker-specific field."

  @type comment :: %{body: String.t(), url: String.t(), created_at: DateTime.t()}
  @type t :: %__MODULE__{}

  @enforce_keys [:number, :title, :url, :created_at]
  defstruct [
    :number,
    :title,
    :url,
    :created_at,
    :board_status,
    :board_status_at,
    :type,
    body: "",
    labels: [],
    comments: []
  ]
end
