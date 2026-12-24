defmodule Koba.Observer.Poller do
  @moduledoc """
  Reads the tickets of each repository at the start and then every five minutes.
  A repository that the workspace finds later gets its first read at once.
  """
  use GenServer
  require Logger

  alias Koba.{Observer, Workspace}

  @interval :timer.minutes(5)

  def start_link(_options), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    Workspace.subscribe()
    {:ok, nil, {:continue, :read}}
  end

  @impl true
  def handle_continue(:read, state), do: read(state)

  @impl true
  def handle_info(:read, state), do: read(state)

  def handle_info(:workspace_observed, state) do
    Enum.each(Workspace.sources() -- known(), &observe/1)
    {:noreply, state}
  end

  # A repository with no open issue is not a source, but its last tickets must go.
  defp read(state) do
    Enum.each(Enum.uniq(known() ++ Workspace.sources()), &observe/1)
    Process.send_after(self(), :read, @interval)
    {:noreply, state}
  end

  defp known, do: Enum.map(Observer.reads(), &elem(&1, 0))

  defp observe(repository) do
    with {:error, reason} <- Observer.observe(repository) do
      Logger.warning("read of #{repository} failed: #{inspect(reason)}")
    end
  end
end
