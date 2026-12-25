defmodule Koba.Tickets.Issue do
  @moduledoc """
  One tracker issue, normalized. It has no tracker-specific field.

  `number` is an integer from GitHub and a text such as `"APP-7"` from Linear.
  `aliases` holds the numbers that the issue had before. `links` holds the
  addresses of the pull requests that the tracker links.
  """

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
    aliases: [],
    links: [],
    comments: []
  ]
end
