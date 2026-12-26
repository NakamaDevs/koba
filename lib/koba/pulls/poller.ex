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

  def handle_info(:run_now, state) do
    observe("manual")
    {:noreply, state}
  end

  defp observe(trigger) do
    Koba.Tasks.record("read-pulls", trigger, [
      {"pulls",
       fn ->
         repositories = Koba.Pulls.sources()

         with :ok <- Koba.Pulls.observe(repositories),
              do: {:ok, "Repositories: #{length(repositories)}"}
       end}
    ])
  end

  defp read do
    observe("schedule")
    Process.send_after(self(), :read, @interval)
    {:noreply, :reads}
  end
end
