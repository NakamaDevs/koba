defmodule Koba.Work.Server do
  @moduledoc """
  Starts the agents and follows them. A headless agent is a program of this process. An agent
  on Rex goes on without Koba.
  """
  use GenServer

  import Ecto.Query, only: [from: 2]

  alias Koba.{Command, Repo, Work}
  alias Koba.Tasks.Lanes
  alias Koba.Work.{Events, Rex, Run}

  @tasks Koba.Work.Programs
  @tick :timer.seconds(3)
  # Each question to a Rex server starts a program, so it is not in each tick.
  @slow 5
  # Seconds without a word of a new agent in a terminal.
  @quiet Application.compile_env(:koba, :work_quiet, 8)
  # A turn of a headless agent, in seconds.
  @limit 4 * 60 * 60

  def start_link(options), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

  @doc "Starts the program of a new run."
  def launch(run), do: GenServer.call(__MODULE__, {:launch, run})

  def say(run, message), do: GenServer.call(__MODULE__, {:say, run.id, message}, 45_000)

  @doc "Sends a key to the terminal of an agent on Rex."
  def key(%Run{place: "rex", block: "" <> _} = run, key), do: Rex.send_key(run, key)
  def key(_run, _key), do: {:error, "This agent has no terminal"}

  @doc "Reads the new lines of an agent now. A hook of the agent asks for this."
  def news(id), do: GenServer.cast(__MODULE__, {:news, id})

  @doc "Ends the program. The worktree and the conversation stay."
  def stop(run), do: GenServer.call(__MODULE__, {:stop, run.id}, 45_000)

  @impl true
  def init(options) do
    # The headless programs ended with the last Koba.
    from(r in Run, where: is_nil(r.finished_at) and r.place == "headless")
    |> Repo.update_all(
      set: [
        state: "interrupted",
        finished_at: DateTime.utc_now(:second),
        message: "Koba started again, so the program ended. Send a message to continue."
      ]
    )

    Koba.Planner.recover()
    # Rex can be slow, and the start does not wait for it.
    Task.Supervisor.start_child(@tasks, &Koba.Model.recover/0)
    tick = Keyword.get(options, :tick, @tick)
    if tick, do: Process.send_after(self(), :tick, tick)
    {:ok, %{tick: tick, count: 0, programs: %{}, reads: MapSet.new(), again: MapSet.new()}}
  end

  @impl true
  def handle_call({:launch, run}, _from, state), do: {:reply, :ok, program(state, run, "")}

  def handle_call({:say, id, message}, _from, state) do
    run = Work.get(id)

    cond do
      # After its answer, the program needs a moment to end.
      Map.has_key?(state.programs, id) and run.state != "waits" and !run.finished_at ->
        {:reply, {:error, "The agent works now. Stop it, or wait for its answer."}, state}

      run.finished_at ->
        case reopen(run) do
          {:ok, run} -> {:reply, :ok, program(state, run, message)}
          error -> {:reply, error, state}
        end

      run.place == "rex" and run.state == "asks" ->
        {:reply, {:error, "The terminal shows a question. Answer it with a key first."}, state}

      run.place == "rex" ->
        case Rex.alive?(run) do
          :no -> {:reply, :ok, program(state, run, message)}
          _ -> {:reply, send_text(run, message), state}
        end

      true ->
        {:reply, :ok, program(state, run, message)}
    end
  end

  def handle_call({:stop, id}, _from, state) do
    run = Work.get(id)
    program = state.programs[id]
    if program, do: Process.exit(program, :kill)

    result =
      if run.place == "rex" and run.session do
        case Rex.close(run) do
          {:error, message} -> if message =~ "not found", do: :ok, else: {:error, message}
          :ok -> :ok
        end
      else
        :ok
      end

    if result == :ok, do: finish(run, "stopped")
    {:reply, result, %{state | programs: Map.delete(state.programs, id)}}
  end

  @impl true
  def handle_cast({:news, id}, state) do
    # A line can come after the read that works now, so another read follows it.
    if id in state.reads do
      {:noreply, %{state | again: MapSet.put(state.again, id)}}
    else
      case Work.get(id) do
        %Run{finished_at: nil} = run -> {:noreply, begin(state, [run], false)}
        _ -> {:noreply, state}
      end
    end
  end

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, state.tick)
    {:noreply, look(state)}
  end

  def handle_info(:look, state), do: {:noreply, look(state)}

  def handle_info({:read, id}, state) do
    if id in state.again, do: news(id)

    {:noreply,
     %{state | reads: MapSet.delete(state.reads, id), again: MapSet.delete(state.again, id)}}
  end

  def handle_info({:DOWN, _ref, :process, pid, reason}, state) do
    case Enum.find(state.programs, fn {_, program} -> program == pid end) do
      {id, _} ->
        if reason not in [:normal, :killed] do
          finish(Work.get(id), "failed", message: "Koba could not start the agent")
        end

        {:noreply, %{state | programs: Map.delete(state.programs, id)}}

      nil ->
        {:noreply, state}
    end
  end

  defp send_text(run, message) do
    with :ok <- Rex.send_text(run, message) do
      Work.update(run, state: "working", message: nil)
      :ok
    end
  end

  defp reopen(run) do
    run
    |> Ecto.Changeset.change(finished_at: nil)
    |> Ecto.Changeset.unique_constraint(:number, name: :work_runs_active)
    |> Repo.update()
    |> case do
      {:ok, run} -> {:ok, run}
      {:error, _} -> {:error, "Another agent already works on this ticket"}
    end
  end

  defp program(state, run, message) do
    {how, prompt} =
      if Work.talked?(run),
        do: {"resume", message},
        else: {"start", String.trim("#{run.prompt}\n\n#{message}")}

    run = Work.update(run, state: "starting", message: nil, session: nil, block: nil)
    command = Work.command(run, how, prompt)

    {:ok, pid} =
      Task.Supervisor.start_child(@tasks, fn ->
        if run.place == "rex",
          do: open(run, command),
          else: Lanes.run("agents", fn -> headless(run, command) end)
      end)

    Process.monitor(pid)
    %{state | programs: Map.put(state.programs, run.id, pid)}
  end

  defp open(run, command) do
    case Rex.new(run.server, Work.label(run), command) do
      {:ok, session, block} -> Work.update(run, session: session, block: block)
      {:error, message} -> finish(run, "failed", message: message)
    end
  end

  defp headless(run, command) do
    Work.update(run, state: "working")
    {output, status} = Command.run(command, timeout: @limit, env: Work.environment())
    result = result(output)
    run = read(Work.get(run.id))
    cost = run.cost + ((result && result["total_cost_usd"]) || 0)

    cond do
      status == 0 and result != nil and result["is_error"] != true ->
        Work.update(run, cost: cost, state: "waits", message: result["result"])

      status == 124 ->
        text = "The agent worked for 4 hours, and Koba stopped it"
        finish(run, "failed", cost: cost, message: text)

      run.state == "failed" ->
        finish(run, "failed", cost: cost)

      true ->
        text = (result && result["result"]) || String.slice(output, -500, 500) || output
        finish(run, "failed", cost: cost, message: text)
    end
  end

  defp result(output) do
    output
    |> String.split("\n")
    |> Enum.find_value(fn line ->
      with "{" <> _ <- line, {:ok, %{"result" => _} = result} <- Jason.decode(line) do
        result
      else
        _ -> nil
      end
    end)
  end

  defp look(state) do
    slow? = rem(state.count, @slow) == 0

    runs = Repo.all(from(r in Run, where: is_nil(r.finished_at)))

    due =
      for run <- runs,
          run.id not in state.reads,
          run.place == "headless" or run.session != nil,
          run.server == nil or slow?,
          do: run

    begin(%{state | count: state.count + 1}, due, slow?)
  end

  defp begin(state, runs, check?) do
    server = self()

    for run <- runs do
      Task.Supervisor.start_child(@tasks, fn ->
        try do
          run = read(run)
          if check? and run.place == "rex", do: check(run)
        after
          send(server, {:read, run.id})
        end
      end)
    end

    %{state | reads: Enum.into(runs, state.reads, & &1.id)}
  end

  @doc false
  def read(run) do
    path = ".koba/runs/#{run.id}/events.jsonl"

    text =
      if run.server, do: Rex.read(run.server, path), else: File.read(Path.join(Work.home(), path))

    # The read can be slow, and the owner can stop the agent in this time.
    with {:ok, text} <- text,
         %Run{finished_at: nil} = run <- Work.get(run.id),
         %{} = changes <- Events.changes(text, run) do
      Work.update(run, changes)
    else
      _ -> run
    end
  end

  defp check(run) do
    alive = if run.state == "ended", do: :no, else: Rex.alive?(run)
    # A stop by the owner can be first.
    run = Work.get(run.id)
    age = DateTime.diff(DateTime.utc_now(), run.changed_at)

    cond do
      run.finished_at != nil or run.session == nil ->
        :ok

      alive == :no ->
        # A pane with an error stays, so that the owner can read it.
        if run.state != "failed", do: Rex.close(run)
        finish(run, if(run.state == "failed", do: "failed", else: "ended"))

      # Claude Code asks for example if the owner trusts the repository, before the first hook.
      alive == :yes and run.state == "starting" and age >= @quiet ->
        Work.update(run,
          state: "asks",
          message: "The terminal asks something before the agent starts."
        )

      true ->
        :ok
    end
  end

  defp finish(run, state, changes \\ []) do
    Work.update(run, [state: state, finished_at: DateTime.utc_now(:second)] ++ changes)
  end
end
