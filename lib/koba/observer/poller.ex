defmodule Koba.Observer.Poller do
  @moduledoc """
  Reads the tickets of each repository at the start and then every five minutes.
  A repository that the workspace finds later gets its first read at once.
  """
  use GenServer
  require Logger

  alias Koba.{Observer, Trackers, Workspace}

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
    observe(Workspace.sources() -- Observer.names())
    {:noreply, state}
  end

  # A repository with no open issue is not a source, but its last tickets must go.
  defp read(state) do
    observe(Enum.uniq(Observer.names() ++ Workspace.sources()))
    Process.send_after(self(), :read, @interval)
    {:noreply, state}
  end

  defp observe([]), do: :ok

  defp observe(repositories) do
    config = Workspace.config()
    linear = Trackers.linear(config, Workspace.local_work())

    # Four at a time, so that one slow answer does not hold all others.
    repositories
    |> Task.async_stream(
      fn repository ->
        {repository, Observer.observe(repository, &Trackers.read(&1, config, linear))}
      end,
      max_concurrency: 4,
      timeout: :infinity
    )
    |> Enum.each(fn
      {:ok, {_repository, :ok}} ->
        :ok

      {:ok, {name, {:error, reason}}} ->
        Logger.warning("read of #{name} failed: #{inspect(reason)}")
    end)
  end
end
