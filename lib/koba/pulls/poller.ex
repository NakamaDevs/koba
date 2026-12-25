defmodule Koba.Pulls.Poller do
  @moduledoc "Reads the pull requests after the first read of the workspace, then every five minutes."
  use GenServer

  @interval :timer.minutes(5)

  def start_link(_options), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    Koba.Workspace.subscribe()
    {:ok, :waits}
  end

  @impl true
  def handle_info(:workspace_observed, :waits), do: read()
  def handle_info(:workspace_observed, state), do: {:noreply, state}
  def handle_info(:read, _state), do: read()

  defp read do
    Koba.Pulls.observe(Koba.Pulls.sources())
    Process.send_after(self(), :read, @interval)
    {:noreply, :reads}
  end
end
