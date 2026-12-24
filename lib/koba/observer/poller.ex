defmodule Koba.Observer.Poller do
  @moduledoc "Reads the repository at the start and then every five minutes."
  use GenServer
  require Logger

  @interval :timer.minutes(5)

  def start_link(repository), do: GenServer.start_link(__MODULE__, repository, name: __MODULE__)

  @impl true
  def init(repository), do: {:ok, repository, {:continue, :read}}

  @impl true
  def handle_continue(:read, repository), do: read(repository)

  @impl true
  def handle_info(:read, repository), do: read(repository)

  defp read(repository) do
    case Koba.Observer.observe(repository) do
      :ok -> :ok
      {:error, reason} -> Logger.warning("read of #{repository} failed: #{inspect(reason)}")
    end

    Process.send_after(self(), :read, @interval)
    {:noreply, repository}
  end
end
