defmodule Koba.Tasks.Server do
  @moduledoc """
  Starts each review at its time or by hand, one at a time, and closes the run when its
  process ends.
  """
  use GenServer
  require Logger

  alias Koba.Tasks
  alias Koba.Tasks.{Review, Schedule}

  @interval :timer.seconds(20)

  def start_link(options), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

  @doc "Starts a run by hand."
  def start(task), do: call({:start, task})
  def stop(run_id), do: call({:stop, run_id})

  defp call(message) do
    GenServer.call(__MODULE__, message)
  catch
    :exit, {:noproc, _} -> {:error, "The tasks of Koba are not on"}
  end

  @impl true
  def init(options) do
    Tasks.interrupt_open_runs()

    state = %{
      active: nil,
      work: options[:work] || (&Review.run/2),
      tick?: Keyword.get(options, :tick?, true)
    }

    if state.tick?, do: send(self(), :tick)
    {:ok, state}
  end

  @impl true
  def handle_call({:start, _task}, _from, %{active: %{task: other}} = state),
    do: {:reply, {:error, "#{other["name"]} runs now. One review runs at a time"}, state}

  def handle_call({:start, task}, _from, state) do
    {run, state} = begin(task, "manual", nil, state)
    {:reply, {:ok, run}, state}
  end

  def handle_call({:stop, id}, _from, %{active: %{run_id: id, pid: pid}} = state) do
    Process.exit(pid, {:shutdown, :stopped})
    {:reply, :ok, state}
  end

  def handle_call({:stop, _id}, _from, state),
    do: {:reply, {:error, "This run is not active"}, state}

  @impl true
  def handle_info(:tick, state) do
    if state.tick?, do: Process.send_after(self(), :tick, @interval)
    {:noreply, start_due(state, DateTime.utc_now(:second))}
  end

  # For tests, with a time.
  def handle_info({:tick, now}, state), do: {:noreply, start_due(state, now)}

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{active: %{ref: ref} = active} = state) do
    case reason do
      :normal -> :ok
      {:shutdown, :stopped} -> Tasks.close(active.run_id, "stopped", nil)
      _ -> Tasks.close(active.run_id, "failed", "Koba had an error in this run")
    end

    {:noreply, %{state | active: nil}}
  end

  def handle_info(_message, state), do: {:noreply, state}

  # All schedules get their first look, also while a run is active.
  defp start_due(state, now) do
    due =
      for task <- Tasks.reviews(),
          setting = Tasks.setting(task, now),
          slot = due(task, setting, now),
          do: {task, slot}

    case {state.active, due} do
      {nil, [{task, slot} | _]} -> task |> begin("schedule", slot, state) |> elem(1)
      _ -> state
    end
  end

  defp due(task, setting, now) do
    slot = task["schedule"] |> Schedule.last(Schedule.to_local(now)) |> Schedule.to_utc()

    if !setting.paused and DateTime.compare(slot, setting.since) != :lt and
         !Tasks.slot_done?(task["id"], slot),
       do: slot
  end

  defp begin(task, trigger, slot, state) do
    run = Tasks.open(task["id"], trigger, slot)
    work = state.work

    {:ok, pid} =
      Task.Supervisor.start_child(Koba.Tasks.Runs, fn -> work.(run, task) end,
        restart: :temporary
      )

    active = %{task: task, run_id: run.id, pid: pid, ref: Process.monitor(pid)}
    {run, %{state | active: active}}
  end
end
