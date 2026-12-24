defmodule Koba.Workspace.Poller do
  @moduledoc "Reads the workspace at the start and then every ten minutes."
  use GenServer
  require Logger

  @interval :timer.minutes(10)

  def start_link(_options), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil), do: {:ok, nil, {:continue, :read}}

  @impl true
  def handle_continue(:read, state), do: read(state)

  @impl true
  def handle_info(:read, state), do: read(state)

  defp read(state) do
    with {:error, reason} <- Koba.Workspace.observe() do
      Logger.warning("read of the GitHub counts failed: #{inspect(reason)}")
    end

    Process.send_after(self(), :read, @interval)
    {:noreply, state}
  end
end
