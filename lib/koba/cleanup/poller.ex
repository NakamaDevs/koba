defmodule Koba.Cleanup.Poller do
  @moduledoc "Reads the leftovers after the first read of the workspace and then every 30 minutes."
  use GenServer
  require Logger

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

  def handle_info(:run_now, state) do
    observe("manual")
    {:noreply, state}
  end

  defp observe(trigger) do
    Koba.Tasks.record("read-leftovers", trigger, [
      {"leftovers",
       fn ->
         with {:error, reason} <- Koba.Cleanup.observe() do
           Logger.warning("read of the closed tickets failed: #{inspect(reason)}")
           {:error, reason}
         end
       end}
    ])
  end

  defp read do
    observe("schedule")
    Process.send_after(self(), :read, Koba.Tasks.read_interval())
    {:noreply, :reads}
  end
end
