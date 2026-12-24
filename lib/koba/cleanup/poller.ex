defmodule Koba.Cleanup.Poller do
  @moduledoc "Reads the leftovers at the start and then every hour. It measures many files."
  use GenServer
  require Logger

  @interval :timer.hours(1)

  def start_link(_options), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil), do: {:ok, nil, {:continue, :read}}

  @impl true
  def handle_continue(:read, state), do: read(state)

  @impl true
  def handle_info(:read, state), do: read(state)

  defp read(state) do
    with {:error, reason} <- Koba.Cleanup.observe() do
      Logger.warning("read of the closed tickets failed: #{inspect(reason)}")
    end

    Process.send_after(self(), :read, @interval)
    {:noreply, state}
  end
end
