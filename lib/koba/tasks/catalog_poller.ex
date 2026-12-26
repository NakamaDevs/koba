defmodule Koba.Tasks.CatalogPoller do
  @moduledoc "Reads the tasks of the repositories after the first read of the workspace, then every hour."
  use GenServer

  @interval :timer.hours(1)

  def start_link(_options), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    Koba.Workspace.subscribe()
    {:ok, :waits}
  end

  @impl true
  def handle_info(:workspace_observed, :reads), do: {:noreply, :reads}

  def handle_info(:run_now, state) do
    observe("manual")
    {:noreply, state}
  end

  def handle_info(_read, _state) do
    observe("schedule")
    Process.send_after(self(), :read, @interval)
    {:noreply, :reads}
  end

  defp observe(trigger),
    do: Koba.Tasks.record("read-tasks", trigger, [{"tasks", &Koba.Tasks.Catalog.observe/0}])
end
