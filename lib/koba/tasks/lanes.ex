defmodule Koba.Tasks.Lanes do
  @moduledoc """
  The queues of the work of a review. See `docs/specs/k16-queues.md`.

  Each lane has a number of places, and the first that asks is the first that starts. The
  lane `checks` also waits while the processor has too much work. A lane of a copy has one
  place. Without this process, `run/2` only does the work.
  """
  use GenServer

  alias Koba.Tasks
  alias Koba.Tasks.Trace

  @every :timer.seconds(5)
  @patience :timer.minutes(5)

  def start_link(options), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

  @doc "Does the work in a place of the lane. A wait is a part of the trace."
  def run(lane, work) do
    case take(lane) do
      nil ->
        work.()

      {:go, ref} ->
        release(ref, work)

      {:wait, ref} ->
        Trace.span("queue", "Wait: #{name(lane)}", fn _ ->
          receive do
            {^ref, :go} -> {:ok, []}
          end
        end)

        release(ref, work)
    end
  end

  defp take(lane) do
    GenServer.call(__MODULE__, {:take, lane})
  catch
    :exit, {:noproc, _} -> nil
  end

  defp release(ref, work) do
    work.()
  after
    GenServer.cast(__MODULE__, {:release, ref})
  end

  defp name({:copy, repository}), do: "another project uses #{repository}"
  defp name(lane), do: "a place for #{lane}"

  @doc "Each lane with its places, its work, and what waits, and the work of the processor."
  def status do
    GenServer.call(__MODULE__, :status)
  catch
    :exit, _ -> nil
  end

  def places do
    %{
      "checks" => max(2, div(System.schedulers_online(), 3)),
      "network" => 6,
      "model" => 4,
      "discord" => 2,
      "agents" => 3
    }
  end

  @doc """
  How much of the processor works, in percent, measured for one second. It is nil when the
  computer does not say it. The load average is not useful: on macOS it is high on a computer
  that has much free time.
  """
  def processor do
    {program, arguments, idle} =
      case :os.type() do
        {:unix, :darwin} -> {"iostat", ~w(-n 0 -c 2 -w 1), 2}
        _ -> {"vmstat", ~w(1 2), 14}
      end

    with path when path != nil <- System.find_executable(program),
         {text, 0} <- System.cmd(path, arguments),
         line = text |> String.split("\n", trim: true) |> List.last(),
         {idle, ""} <- line |> String.split() |> Enum.at(idle, "") |> Integer.parse() do
      100 - idle
    else
      _ -> nil
    end
  end

  @impl true
  def init(options) do
    state = %{
      places: options[:places] || places(),
      measure: options[:measure] || (&processor/0),
      limit: options[:limit] || 85,
      # The last measure, and if a check can still use it.
      processor: nil,
      fresh?: false,
      every: options[:every] || @every,
      patience: options[:patience] || @patience,
      measuring?: false,
      busy: %{},
      waiting: []
    }

    {:ok, state}
  end

  @impl true
  def handle_call({:take, lane}, {pid, _}, state) do
    ref = Process.monitor(pid)
    state = %{state | waiting: state.waiting ++ [{ref, lane, pid, now()}]}
    # The answer says it when the work can start at once, without a message.
    {state, started} = start(state)
    for {other, _, pid, _} <- started, other != ref, do: send(pid, {other, :go})
    go? = Enum.any?(started, &(elem(&1, 0) == ref))
    {:reply, {if(go?, do: :go, else: :wait), ref}, state}
  end

  def handle_call(:status, _from, state) do
    lanes =
      for {lane, places} <- Enum.sort(state.places) do
        %{
          lane: lane,
          places: places,
          busy: busy(state, lane),
          waiting: Enum.count(state.waiting, &(elem(&1, 1) == lane))
        }
      end

    {:reply, %{lanes: lanes, processor: state.processor, limit: state.limit}, state}
  end

  @impl true
  def handle_cast({:release, ref}, state) do
    Process.demonitor(ref, [:flush])
    {:noreply, state |> forget(ref) |> next()}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _, _}, state),
    do: {:noreply, state |> forget(ref) |> next()}

  def handle_info({:processor, percent}, state),
    do: {:noreply, next(%{state | measuring?: false, processor: percent, fresh?: true})}

  defp forget(state, ref) do
    waiting = Enum.reject(state.waiting, &(elem(&1, 0) == ref))
    %{state | busy: Map.delete(state.busy, ref), waiting: waiting}
  end

  defp next(state) do
    {state, started} = start(state)
    for {ref, _, pid, _} <- started, do: send(pid, {ref, :go})
    state
  end

  # Starts all that can start, in the order of the queue.
  defp start(state) do
    {state, started} =
      Enum.reduce(state.waiting, {state, []}, fn {ref, lane, _, since} = one, {state, started} ->
        patient? = busy(state, "checks") == 0 and now() - since >= state.patience

        if free?(state, lane) and (lane != "checks" or calm?(state) or patient?) do
          waiting = List.delete(state.waiting, one)
          state = %{state | busy: Map.put(state.busy, ref, lane), waiting: waiting}
          # The next check needs a new measure, which has the work of this one.
          {if(lane == "checks", do: %{state | fresh?: false}, else: state), [one | started]}
        else
          {state, started}
        end
      end)

    Tasks.broadcast(:lanes)
    {measure(state), started}
  end

  defp calm?(state), do: state.fresh? and (state.processor || 0) < state.limit

  # The first check starts after one measure. With a busy processor, Koba measures again later.
  defp measure(%{measuring?: false} = state) do
    if free?(state, "checks") and Enum.any?(state.waiting, &(elem(&1, 1) == "checks")) do
      lanes = self()
      wait = if state.fresh?, do: state.every, else: 0

      spawn_link(fn ->
        Process.sleep(wait)
        send(lanes, {:processor, state.measure.()})
      end)

      %{state | measuring?: true}
    else
      state
    end
  end

  defp measure(state), do: state

  defp free?(state, lane), do: busy(state, lane) < Map.get(state.places, lane, 1)
  defp busy(state, lane), do: Enum.count(state.busy, fn {_, busy} -> busy == lane end)
  defp now, do: System.monotonic_time(:millisecond)
end
