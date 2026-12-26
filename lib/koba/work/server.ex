defmodule Koba.Work.Server do
  @moduledoc """
  Starts the agents and follows them. A headless agent is a program of this process. An agent
  on Rex goes on without Koba.
  """
  use GenServer

  import Ecto.Query, only: [from: 2]

  alias Koba.{Command, Repo, Work}
  alias Koba.Tasks.Lanes
  alias Koba.Work.{Attempts, Events, Question, Questions, Rex, Run, Runner}

  @tasks Koba.Work.Programs
  @tick :timer.seconds(3)
  @end_of_program :timer.seconds(15)
  # Each question to a Rex server starts a program, so it is not in each tick.
  @slow 5
  # Seconds without a word of a new agent in a terminal.
  @quiet Application.compile_env(:koba, :work_quiet, 8)
  # A turn of a headless agent, in seconds.
  @limit 4 * 60 * 60

  def start_link(options), do: GenServer.start_link(__MODULE__, options, name: __MODULE__)

  @doc "Starts the program of a new run. A run with steps can start at a later step."
  def launch(run, step \\ nil), do: GenServer.call(__MODULE__, {:launch, run, step})

  @doc "Gives a run with steps the words of the owner, or sends it to a step, or both."
  def guide(run, step, text),
    do: GenServer.call(__MODULE__, {:guide, run.id, step, text}, 45_000)

  @doc "Sends a message. `words` are the ones of the owner, for the questions that it closes."
  def say(run, message, words),
    do: GenServer.call(__MODULE__, {:say, run.id, message, words}, 45_000)

  @doc "Gives an answer to a question. This process does it, so a second click finds the first one."
  def answer(question_id, answer),
    do: GenServer.call(__MODULE__, {:answer, question_id, answer}, 45_000)

  @doc "Sends a key to the terminal of an agent on Rex."
  def key(%Run{place: "rex", block: "" <> _} = run, key), do: Rex.send_key(run, key)
  def key(_run, _key), do: {:error, "This agent has no terminal"}

  @doc "Reads the new lines of an agent now. A hook of the agent asks for this."
  def news(id), do: GenServer.cast(__MODULE__, {:news, id})

  @doc "A headless attempt does not end. This process has the one that waits for its program."
  def stuck(run, attempt, reason),
    do: GenServer.cast(__MODULE__, {:stuck, run, attempt.id, reason})

  @doc "Ends the program. The worktree and the conversation stay."
  def stop(run), do: GenServer.call(__MODULE__, {:stop, run.id}, 45_000)

  @impl true
  def init(options) do
    # The headless programs ended with the last Koba.
    from(r in Run,
      where: is_nil(r.finished_at) and r.place == "headless" and r.mode == "single"
    )
    |> Repo.update_all(set: [state: "interrupted", finished_at: DateTime.utc_now(:second)])

    Koba.Planner.recover()
    # Rex can be slow, and the start does not wait for it.
    Task.Supervisor.start_child(@tasks, &Koba.Model.recover/0)
    tick = Keyword.get(options, :tick, @tick)
    if tick, do: Process.send_after(self(), :tick, tick)

    {:ok,
     %{
       tick: tick,
       count: 0,
       programs: %{},
       # The processes that take a run with steps to its next step, by their ID.
       runners: %{},
       reads: MapSet.new(),
       again: MapSet.new()
     }, {:continue, :resume}}
  end

  @impl true
  def handle_continue(:resume, state) do
    runs = Repo.all(from(r in Run, where: is_nil(r.finished_at) and r.mode == "steps"))
    {:noreply, Enum.reduce(runs, state, &runner(&2, &1, fn -> Runner.resume(&1) end))}
  end

  @impl true
  def handle_call({:launch, %{mode: "steps"} = run, step}, _from, state),
    do: {:reply, :ok, runner(state, run, fn -> Runner.go(run, step: step) end)}

  def handle_call({:launch, run, _step}, _from, state),
    do: {:reply, :ok, program(state, run, "", [])}

  def handle_call({:guide, id, step, text}, _from, state) do
    run = Work.get(id)
    questions = Questions.open(run)
    attempts = Attempts.list(run)
    open = Attempts.open(attempts)
    koba = Enum.find(questions, &(&1.position == 9))

    cond do
      step ->
        state = kill_runners(state, run)

        with :ok <- Runner.halt(run), {:ok, run} <- reopen(run) do
          Attempts.go_back(run, step)
          Questions.close(questions, "message", text)
          run = Runner.words(run, text || "")
          Work.update(run, state: "starting", message: nil)
          {:reply, :ok, runner(state, run, fn -> Runner.go(run, step: step) end)}
        else
          error -> {:reply, error, state}
        end

      text != nil and koba != nil ->
        answered(state, koba, text)

      open != nil and text != nil and open.kind != "program" and run.place == "rex" and
          open.block != nil ->
        {:reply, Rex.send_text(run, text), state}

      open != nil ->
        {:reply, {:error, "The agent works now. Stop it, or wait for its answer."}, state}

      run.finished_at == nil and text == nil ->
        {:reply, {:error, "Write a message, or select a step"}, state}

      run.state == "waits" and run.step == 20 and questions == [] ->
        {:reply, {:error, "All steps are done. Select the step that Koba does again."}, state}

      true ->
        case reopen(run) do
          {:ok, run} ->
            Questions.close(questions, "message", text)
            run = Runner.words(run, text || "")
            Work.update(run, state: "starting", message: nil)
            last = List.last(attempts)
            step = if last && last.state in ~w(stopped failed), do: last.step
            {:reply, :ok, runner(state, run, fn -> Runner.go(run, step: step) end)}

          error ->
            {:reply, error, state}
        end
    end
  end

  def handle_call({:say, id, message, words}, _from, state) do
    run = Work.get(id)
    questions = Questions.open(run)

    done = fn -> Questions.close(questions, "message", words) end
    deliver(state, run, message, questions, done)
  end

  def handle_call({:answer, id, answer}, _from, state) do
    question = Questions.get(id)
    run = question && Work.get(question.run_id)

    cond do
      question == nil ->
        {:reply, {:error, "Koba does not know this question"}, state}

      question.state == "answered" ->
        {:reply, {:error, "This question already has an answer: #{question.answer}"}, state}

      question.state == "closed" ->
        {:reply, {:error, "This question is closed"}, state}

      run.mode == "steps" ->
        answered(state, question, answer)

      run.state in ~w(starting working) ->
        {:reply, {:error, "The agent works now. Answer when it stops."}, state}

      true ->
        answers =
          for other <- Questions.open(run),
              do: {other, if(other.id == id, do: answer, else: other.selected)}

        if Enum.all?(answers, &elem(&1, 1)),
          do: send_answers(state, run, answers),
          else: select(state, question, answer)
    end
  end

  def handle_call({:stop, id}, _from, state) do
    run = Work.get(id)
    if run.mode == "steps", do: stop_steps(state, run), else: stop_single(state, run)
  end

  # Another question can still wait, so the runner decides if the next step starts.
  defp answered(state, question, answer) do
    run = Work.get(question.run_id)

    case Runner.answer(question, answer) do
      :stop ->
        finish(run, "stopped")
        {:reply, :ok, state}

      :go when run.finished_at == nil ->
        {:reply, :ok, runner(state, run, fn -> Runner.go(run) end)}

      :go ->
        {:reply, :ok, state}
    end
  end

  defp stop_steps(state, run) do
    # The process first, so that it does not start another step.
    state = kill_runners(state, run)

    case Runner.halt(run) do
      :ok ->
        Questions.close(Questions.open(run), "stop", nil)
        finish(run, "stopped")
        {:reply, :ok, state}

      error ->
        {:reply, error, state}
    end
  end

  defp stop_single(state, %{id: id} = run) do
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

    if result == :ok do
      Questions.close(Questions.open(run), "stop", nil)
      finish(run, "stopped")
    end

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

  def handle_cast({:stuck, run, attempt, reason}, state) do
    # The attempt can end before this, and then its process works on the next one.
    open = run |> Attempts.list() |> Attempts.open()

    if open && open.id == attempt && Work.get(run.id).finished_at == nil do
      state = kill_runners(state, run)
      # Without this time, the next look does not count the attempt and does not come here again.
      Attempts.update(open, watched_at: nil)
      {:noreply, runner(state, run, fn -> Runner.ended(run, attempt, reason) end)}
    else
      {:noreply, state}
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
        {id, runners} = Map.pop(state.runners, pid)
        # At the end of Koba (`:shutdown`) the step did not fail. The next start goes on with it.
        if id && reason not in [:normal, :killed, :shutdown], do: Runner.crashed(%Run{id: id})
        {:noreply, %{state | runners: runners}}
    end
  end

  defp runner(state, run, work) do
    {:ok, pid} = Task.Supervisor.start_child(@tasks, work)
    Process.monitor(pid)
    %{state | runners: Map.put(state.runners, pid, run.id)}
  end

  # On Rex, a runner that ends in the middle can leave a tab that Koba does not know. It sees the
  # stop by itself.
  defp kill_runners(state, %{place: "rex"}), do: state

  defp kill_runners(state, %{id: id}) do
    {own, others} = Map.split_with(state.runners, fn {_, run} -> run == id end)

    for {pid, _} <- own do
      ref = Process.monitor(pid)
      Process.exit(pid, :kill)
      # Nothing of it may write after the stop.
      receive do: ({:DOWN, ^ref, :process, _, _} -> :ok)
    end

    %{state | runners: others}
  end

  defp select(state, question, answer) do
    Questions.select(question, answer)
    Work.broadcast()
    {:reply, {:ok, :selected}, state}
  end

  defp send_answers(state, run, answers) do
    questions = Enum.map(answers, &elem(&1, 0))
    done = fn -> Questions.answered(answers) end
    deliver(state, run, message(answers), questions, done)
  end

  defp message(answers) do
    texts =
      for {question, answer} <- answers do
        own = if answer in Question.names(question), do: "", else: " (the words of the owner)"
        "Question: #{question.parts["question"]}\nAnswer#{own}: #{answer}"
      end

    Enum.join(["The owner answered." | texts], "\n\n")
  end

  # Gives the message to the agent, in its terminal or with a new start of its program. `done`
  # closes the questions: after a terminal took the message, but before a program starts, because
  # the program opens them again when it cannot give the message.
  defp deliver(state, run, message, questions, done) do
    run = settle(state.programs[run.id], run)

    start = fn run ->
      done.()
      {:reply, :ok, program(state, run, message, questions)}
    end

    cond do
      Map.has_key?(state.programs, run.id) and run.state != "waits" and !run.finished_at ->
        {:reply, {:error, "The agent works now. Stop it, or wait for its answer."}, state}

      run.finished_at ->
        case reopen(run) do
          {:ok, run} -> start.(run)
          error -> {:reply, error, state}
        end

      run.place == "rex" and run.state == "asks" ->
        {:reply, {:error, "The terminal shows a question. Answer it with a key first."}, state}

      run.place == "rex" and Rex.alive?(run) != :no ->
        with :ok <- Rex.send_text(run, message) do
          done.()
          Work.update(run, state: "working", message: nil)
          {:reply, :ok, state}
        else
          error -> {:reply, error, state}
        end

      true ->
        start.(run)
    end
  end

  # The agent said its last word, but its program needs a moment to end. Without this wait, it would
  # write its old message over the new state, and two programs would have the same conversation.
  defp settle(program, %{place: "headless", state: "waits"} = run) when program != nil do
    ref = Process.monitor(program)

    receive do
      {:DOWN, ^ref, :process, _, _} -> Work.get(run.id)
    after
      @end_of_program ->
        Process.demonitor(ref, [:flush])
        %{run | state: "working"}
    end
  end

  defp settle(_program, run), do: run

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

  # When the agent does not get the message, its questions open again.
  defp program(state, run, message, questions) do
    {how, prompt} =
      if Work.talked?(run),
        do: {"resume", message},
        else: {"start", String.trim("#{run.prompt}\n\n#{message}")}

    run = Work.update(run, state: "starting", message: nil, session: nil, block: nil)
    command = Work.command(run, how, prompt)

    {:ok, pid} =
      Task.Supervisor.start_child(@tasks, fn ->
        if run.place == "rex",
          do: open(run, command, questions),
          else: Lanes.run("agents", fn -> headless(run, command, questions) end)
      end)

    Process.monitor(pid)
    %{state | programs: Map.put(state.programs, run.id, pid)}
  end

  defp open(run, command, questions) do
    case Rex.new(run.server, Work.label(run), command) do
      {:ok, session, block} ->
        Work.update(run, session: session, block: block)

      {:error, message} ->
        Questions.reopen(questions)
        finish(run, "failed", message: message)
    end
  end

  defp headless(run, command, questions) do
    before = prompts(run)
    Work.update(run, state: "working")
    {output, status} = Command.run(command, timeout: @limit, env: Work.environment())
    result = Work.result(output)
    run = read(Work.get(run.id))
    cost = run.cost + ((result && result["total_cost_usd"]) || 0)
    if status != 0 and prompts(run) <= before, do: Questions.reopen(questions)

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

  # Claude Code gives this event when it takes a message.
  defp prompts(run), do: Enum.count(run.events, &(&1["event"] == "UserPromptSubmit"))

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
          if run.mode == "steps" do
            Runner.look(run, check?)
          else
            run = read(run)
            if check? and run.place == "rex", do: check(run)
          end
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

    with {:ok, text} <- Work.file(run, path),
         {:ok, %Run{} = run} <- Repo.transaction(fn -> save(run.id, text) end) do
      Work.broadcast()
      run
    else
      _ -> run
    end
  end

  # The read can be slow, and the owner can stop the agent in this time. Two reads can also have the
  # same lines, so the second one waits here.
  defp save(id, text) do
    run =
      Repo.one(from(r in Run, where: r.id == ^id and is_nil(r.finished_at), lock: "FOR UPDATE"))

    with %Run{} <- run, %{} = changes <- Events.changes(text, run) do
      {questions, changes} = Map.pop!(changes, :questions)
      Questions.record(run, questions)
      Work.save(run, changes)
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
