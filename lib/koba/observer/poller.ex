defmodule Koba.Observer.Poller do
  @moduledoc """
  Reads the tickets of each repository at the start and then every 30 minutes.
  A repository that the workspace finds later gets its first read at once.
  """
  use GenServer
  require Logger

  alias Koba.{Observer, Trackers, Workspace}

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

  def handle_info(:run_now, state) do
    observe_all("manual")
    {:noreply, state}
  end

  def handle_info(:workspace_observed, state) do
    observe(Workspace.sources() -- Observer.names())
    {:noreply, state}
  end

  # Koba made a ticket there.
  def handle_info({:read, repository}, state) do
    observe([repository])
    {:noreply, state}
  end

  # A repository with no open issue is not a source, but its last tickets must go.
  defp observe_all(trigger) do
    Koba.Tasks.record("read-tickets", trigger, [
      {"tickets",
       fn ->
         repositories = Enum.uniq(Observer.names() ++ Workspace.sources())

         case observe(repositories) do
           0 -> {:ok, "Repositories: #{length(repositories)}"}
           failed -> {:error, "#{failed} of #{length(repositories)} repositories failed"}
         end
       end}
    ])
  end

  defp read(state) do
    observe_all("schedule")
    Process.send_after(self(), :read, Koba.Tasks.read_interval())
    {:noreply, state}
  end

  # Gives the number of repositories that failed.
  defp observe([]), do: 0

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
    |> Enum.count(fn
      {:ok, {_repository, :ok}} ->
        false

      {:ok, {name, {:error, reason}}} ->
        Logger.warning("read of #{name} failed: #{inspect(reason)}")
        true
    end)
  end
end
