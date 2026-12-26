defmodule Koba.Tasks.Server do
  @moduledoc """
  Starts each review at its time or by hand, and closes the run when its process ends. What
  cannot start now waits in a list, which a restart of Koba empties.
  """
  use GenServer
  require Logger

  alias Koba.Tasks
  alias Koba.Tasks.{Review, Schedule}

  @interval :timer.seconds(20)
  @at_a_time 3

  def start_link(options), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

  @doc "Starts a run by hand, or puts it in the queue: `{:ok, :started | :queued}`."
  def start(task), do: call({:start, task})
  def stop(run_id), do: call({:stop, run_id})

  @doc "Runs one step again in a run that ended, for some of its projects."
  def start_step(task, run, key, item_ids), do: call({:step, task, run.id, key, item_ids})

  @doc "What waits: `:number`, `:task`, and `:about`."
  def queue do
    case call(:queue) do
      queue when is_list(queue) -> queue
      _ -> []
    end
  end

  def remove(number), do: call({:remove, number})

  defp call(message) do
    GenServer.call(__MODULE__, message)
  catch
    :exit, {:noproc, _} -> {:error, "The tasks of Koba are not on"}
  end

  @impl true
  def init(options) do
    Tasks.interrupt_open_runs()

    state = %{
      active: %{},
      queue: [],
      work: options[:work] || (&Review.run/2),
      step: options[:step] || (&Review.run_step/4),
      tick?: Keyword.get(options, :tick?, true)
    }

    if state.tick?, do: send(self(), :tick)
    {:ok, state}
  end

  # A job is a whole run, or a step by hand in a run that ended.
  @impl true
  def handle_call({:start, task}, _from, state),
    do: ask(%{id: {:start, task["id"]}, task: task, about: "a new run"}, state)

  def handle_call({:step, task, run_id, key, item_ids}, _from, state) do
    count = length(item_ids)
    projects = if count == 1, do: "1 project", else: "#{count} projects"
    about = "#{Tasks.step_name(key)}, #{projects}"
    ask(%{id: {:step, run_id, key, item_ids}, task: task, run_id: run_id, about: about}, state)
  end

  def handle_call({:stop, id}, _from, state) do
    case Enum.find(state.active, fn {_, active} -> active.run_id == id end) do
      nil ->
        {:reply, {:error, "This run is not active"}, state}

      {_, active} ->
        Process.exit(active.pid, {:shutdown, :stopped})
        {:reply, :ok, state}
    end
  end

  def handle_call(:queue, _from, state), do: {:reply, state.queue, state}

  def handle_call({:remove, number}, _from, state) do
    Tasks.broadcast(:queue)
    {:reply, :ok, %{state | queue: Enum.reject(state.queue, &(&1.number == number))}}
  end

  defp ask(job, state) do
    cond do
      Enum.any?(state.queue, &(&1.id == job.id)) ->
        {:reply, {:ok, :queued}, state}

      free?(job, state) ->
        {:reply, {:ok, :started}, begin(job, state)}

      true ->
        job = Map.put(job, :number, System.unique_integer([:positive, :monotonic]))
        Tasks.broadcast(:queue)
        {:reply, {:ok, :queued}, %{state | queue: state.queue ++ [job]}}
    end
  end

  # A run has one job at a time, and a task has one new run at a time.
  defp free?(job, state) do
    active = Map.values(state.active)

    length(active) < @at_a_time and
      not Enum.any?(active, fn other ->
        if job[:run_id],
          do: other.run_id == job.run_id,
          else: other.new? and other.task["id"] == job.task["id"]
      end)
  end

  @impl true
  def handle_info(:tick, state) do
    if state.tick?, do: Process.send_after(self(), :tick, @interval)
    {:noreply, start_due(state, DateTime.utc_now(:second))}
  end

  # For tests, with a time.
  def handle_info({:tick, now}, state), do: {:noreply, start_due(state, now)}

  def handle_info({:DOWN, ref, :process, _pid, reason}, state)
      when is_map_key(state.active, ref) do
    {active, rest} = Map.pop!(state.active, ref)

    case reason do
      :normal -> :ok
      {:shutdown, :stopped} -> Tasks.close(active.run_id, "stopped", nil)
      _ -> Tasks.close(active.run_id, "failed", "Koba had an error in this run")
    end

    {:noreply, start_queue(%{state | active: rest})}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp start_queue(state) do
    Enum.reduce(state.queue, state, fn job, state ->
      if free?(job, state),
        do: begin(job, %{state | queue: List.delete(state.queue, job)}),
        else: state
    end)
  end

  # All schedules get their first look, also while a run is active.
  defp start_due(state, now) do
    due =
      for task <- Tasks.reviews(),
          setting = Tasks.setting(task, now),
          slot = due(task, setting, now),
          do: %{id: {:start, task["id"]}, task: task, slot: slot}

    Enum.reduce(due, state, &if(free?(&1, &2), do: begin(&1, &2), else: &2))
  end

  defp due(task, setting, now) do
    slot = task["schedule"] |> Schedule.last(Schedule.to_local(now)) |> Schedule.to_utc()

    if !setting.paused and DateTime.compare(slot, setting.since) != :lt and
         !Tasks.slot_done?(task["id"], slot),
       do: slot
  end

  defp begin(%{run_id: run_id, id: {:step, _, key, item_ids}, task: task}, state) do
    case Tasks.reopen(task["id"], run_id) do
      nil -> state
      run -> work(run, task, false, fn -> state.step.(run, task, key, item_ids) end, state)
    end
  end

  defp begin(%{task: task} = job, state) do
    slot = job[:slot]
    run = Tasks.open(task["id"], if(slot, do: "schedule", else: "manual"), slot)
    work(run, task, true, fn -> state.work.(run, task) end, state)
  end

  defp work(run, task, new?, work, state) do
    {:ok, pid} = Task.Supervisor.start_child(Koba.Tasks.Runs, work, restart: :temporary)
    active = %{task: task, run_id: run.id, new?: new?, pid: pid}
    put_in(state.active[Process.monitor(pid)], active)
  end
end
