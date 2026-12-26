defmodule KobaWeb.Refresh do
  @moduledoc """
  Limits how often a page reads its data again. A run can report many times each second.

  The first message loads at once. The messages of the next `:page_pause` milliseconds give
  one more load, at the end of that time.
  """

  import Phoenix.Component, only: [assign: 2]

  def soon(socket, load) do
    case socket.assigns[:refresh] do
      nil -> socket |> load.() |> wait(:quiet)
      _waiting -> assign(socket, refresh: :again)
    end
  end

  @doc "The page calls this for the message `:refresh`."
  def due(%{assigns: %{refresh: :again}} = socket, load), do: socket |> load.() |> wait(:quiet)
  def due(socket, _load), do: assign(socket, refresh: nil)

  defp wait(socket, state) do
    case Application.get_env(:koba, :page_pause, 500) do
      0 ->
        socket

      pause ->
        Process.send_after(self(), :refresh, pause)
        assign(socket, refresh: state)
    end
  end
end
