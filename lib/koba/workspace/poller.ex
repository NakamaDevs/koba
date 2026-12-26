defmodule Koba.Workspace.Poller do
  @moduledoc """
  Reads the workspace at the start and then every 30 minutes. A change of
  `koba.json` starts a read at once.
  """
  use GenServer
  require Logger

  @file_interval :timer.seconds(5)

  def start_link(_options), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    Process.send_after(self(), :file, @file_interval)
    Process.send_after(self(), :read, Koba.Tasks.read_interval())
    {:ok, nil, {:continue, :read}}
  end

  @impl true
  def handle_continue(:read, _changed_at), do: read()

  @impl true
  def handle_info(:read, _changed_at) do
    Process.send_after(self(), :read, Koba.Tasks.read_interval())
    read()
  end

  def handle_info(:run_now, _changed_at), do: read("manual")

  def handle_info(:file, changed_at) do
    Process.send_after(self(), :file, @file_interval)
    if changed_at() == changed_at, do: {:noreply, changed_at}, else: read()
  end

  defp read(trigger \\ "schedule") do
    # First the time, so that a change during the read starts one more.
    changed_at = changed_at()

    Koba.Tasks.record("read-workspace", trigger, [
      {"file",
       fn ->
         with {:error, message} <- Koba.Workspace.read_config() do
           Logger.warning(message)
           {:error, message}
         end
       end},
      {"repositories",
       fn ->
         with {:error, reason} <- Koba.Workspace.observe() do
           Logger.warning("read of the GitHub counts failed: #{inspect(reason)}")
           {:error, reason}
         end
       end}
    ])

    {:noreply, changed_at}
  end

  defp changed_at do
    case File.stat(Koba.Workspace.config_path()) do
      {:ok, stat} -> {stat.mtime, stat.size}
      {:error, _} -> nil
    end
  end
end
