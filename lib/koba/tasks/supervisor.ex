defmodule Koba.Tasks.Supervisor do
  @moduledoc "The scheduler and the runs. When one of them ends with an error, both start again."
  use Supervisor

  def start_link(options), do: Supervisor.start_link(__MODULE__, options, name: __MODULE__)

  @impl true
  def init(options) do
    Supervisor.init(
      [
        {Koba.Tasks.Lanes, options[:lanes] || []},
        {Task.Supervisor, name: Koba.Tasks.Runs},
        {Koba.Tasks.Server, options}
      ],
      strategy: :one_for_all
    )
  end
end
