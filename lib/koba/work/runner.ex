defmodule Koba.Work.Runner do
  @moduledoc """
  Takes a run with steps from one step to the next. See `docs/specs/k23-steps-to-the-end.md`.

  The database has all that it needs, so it can go on after a new start of Koba. Two processes can
  look at the same end of a step: the database accepts only one next attempt. On Rex, each attempt
  is a program in its own tab, and goes on without Koba. Headless, this process waits for it.
  """

  import Ecto.Query, only: [from: 2]

  alias Koba.{Command, Instructions, Repo, Work, Workspace}
  alias Koba.Tasks.Lanes

  alias Koba.Work.{
    Attempt,
    Attempts,
    Decision,
    Events,
    Evidence,
    Next,
    Notice,
    Outcome,
    Questions,
    Rex,
    Run,
    Server,
    Steps
  }

  # Seconds without a word of a new Claude session in a tab.
  @quiet Application.compile_env(:koba, :work_quiet, 8)
  # The seconds after which Koba ends an attempt. `silent` is for a session without a new line, `tool`
  # for one tool or one program, and `attempt` for all its work. After `person`, Koba tells the owner
  # that another person did not act, and after `rex` the page says that Rex does not answer.
  @limits %{
    silent: 15 * 60,
    tool: 60 * 60,
    attempt: 4 * 60 * 60,
    person: 24 * 60 * 60,
    rex: 5 * 60
  }
  @programs %{
    1 => "koba:ticket",
    6 => "koba:base",
    8 => "koba:commit",
    9 => "koba:checks",
    12 => "koba:pull-request",
    13 => "koba:main",
    14 => "koba:tests",
    20 => "koba:report"
  }
  @owner [15, 18]

  @remind "Koba has no handoff of this step. Write it now, give it to Koba with the program " <>
            "`handoff`, and then stop."
  @again "Koba started again, so your program ended. Go on with this step. At the end, give the " <>
           "handoff to Koba with the program `handoff`, and then stop."
  @go_on "Claude works again. Go on with this step. At the end, give the handoff to Koba with the " <>
           "program `handoff`, and then stop."

  defp limits, do: Map.merge(@limits, Application.get_env(:koba, :work_limits, %{}))

  ## From step to step

  @doc "Starts what comes next. With `:step`, it starts this step."
  def go(run, options \\ []) do
    run = Work.get(run.id)
    if run.finished_at == nil, do: decide(run, options), else: :ok
  end

  defp decide(run, options) do
    attempts = Attempts.list(run)
    questions = Questions.all(run)

    case Instructions.read(run.repository) do
      {:ok, %{note: nil} = instructions} ->
        # The owner can correct this during the run.
        unchecked? = unchecked?(run.repository, run.parts, instructions)

        run =
          if run.unchecked == unchecked?, do: run, else: Work.update(run, unchecked: unchecked?)

        step = options[:step] || after_answer(questions, attempts)

        decision =
          if step && !Attempts.open(attempts),
            do: {:start, step},
            else: Next.after_last(attempts, next_options(run, attempts, questions, instructions))

        act(decision, run, attempts, instructions)

      # Without the files, Koba could use its own program for a push that the repository forbids.
      {:ok, %{note: note}} ->
        stop(run, "failed", "Koba could not read the instructions of the repository. #{note}")

      {:error, message} ->
        stop(run, "failed", message)
    end
  end

  @doc """
  If step 9 has nothing to run, because the repository has no checks and names no program. Koba then
  has no evidence, and asks the owner before the first push.
  """
  def unchecked?(repository, parts, instructions) do
    programs(%{repository: repository, parts: parts}, 9, instructions) == [{".", @programs[9]}] and
      Evidence.checks(repository) == []
  end

  defp next_options(run, attempts, questions, instructions) do
    [
      not_needed: not_needed(run, attempts, instructions),
      needed_steps:
        for(q <- questions, q.state == "open", not Evidence.koba?(q), do: q.needed_step),
      review_valid?: Evidence.review_valid?(attempts),
      from:
        questions
        |> Enum.filter(&(limit?(&1) and &1.state != "open"))
        |> Enum.map(& &1.line)
        |> Enum.max(fn -> 0 end)
    ]
  end

  defp limit?(question), do: question.reason in ["koba:limit", "koba:evidence"]

  # The owner answered what Koba asked after the last attempt, so this step starts.
  defp after_answer(questions, attempts) do
    question =
      Enum.find(
        questions,
        &(limit?(&1) and &1.state != "open" and &1.answer != nil and &1.line == length(attempts))
      )

    cond do
      question == nil -> nil
      question.answer in ["Do it", "Go on"] -> question.needed_step
      true -> question.parts["again"] || question.needed_step
    end
  end

  # Step 4 has no session: a question stops only the step that needs its answer.
  defp not_needed(run, attempts, instructions) do
    criteria = (Attempts.handoffs(attempts)[3] || %{})["criteria"] || []
    steps = Steps.list(run.repository, files(run, instructions))

    for step <- steps, not needed?(step, criteria, run, instructions), do: step.number
  end

  defp needed?(%{skip?: true}, _criteria, _run, _instructions), do: false

  defp needed?(step, criteria, run, instructions) do
    text? = step.from != :koba or Enum.any?(step.files, &(&1.text != "" and not &1.skipped))
    program? = Steps.programs(step.number, files(run, instructions)) != []

    case step.number do
      4 -> program?
      15 -> program? or Enum.any?(criteria, & &1["owner"])
      17 -> program?
      number when number in [16, 18] -> program? or text?
      _ -> true
    end
  end

  defp files(run, instructions),
    do: List.wrap(instructions.parent) ++ Instructions.parts(instructions.children, run.parts)

  defp programs(run, step, instructions) do
    case Steps.programs(step, files(run, instructions)) do
      [] ->
        if @programs[step], do: [{".", @programs[step]}], else: []

      own ->
        for %{part: part, program: program} <- own,
            do: {if(part == "", do: ".", else: part), program}
    end
  end

  defp act({:start, step}, run, attempts, instructions) do
    programs = programs(run, step, instructions)

    cond do
      programs != [] -> start(run, attempts, step, "program", nil, instructions)
      step in @owner -> owner(run, attempts, step, instructions)
      true -> claude(run, attempts, step, "claude", instructions)
    end
  end

  defp act({:claude, step}, run, attempts, instructions),
    do: claude(run, attempts, step, "claude", instructions)

  defp act({:fix, step}, run, attempts, instructions),
    do: claude(run, attempts, step, "fix", instructions)

  defp act({:ask, kind, step, text}, run, attempts, _) do
    last = List.last(attempts)
    reason = if kind == :evidence, do: "evidence", else: "limit"
    Questions.ask_koba(run, last, reason, step, parts(kind, run, last, step, text))
    run |> Work.update(state: "waits", message: text) |> Notice.stopped(:question)
  end

  defp act({:wait, :questions}, run, _, _) do
    run
    |> Work.update(state: "waits", message: "The next step needs your answer.")
    |> Notice.stopped(:question)
  end

  defp act({:wait, _}, _run, _, _), do: :ok

  # The run stays the agent of the ticket, as an agent with one conversation, so the ticket is "done".
  defp act(:done, run, attempts, _) do
    message = List.last(attempts).message

    run
    |> Work.update(state: "waits", step: 20, step_text: nil, message: message)
    |> Notice.stopped(:done)
  end

  defp claude(run, attempts, step, kind, instructions) do
    prompt =
      if kind == "fix",
        do: Work.fix_prompt(run, attempts, instructions: instructions),
        else: Work.step_prompt(run, step, attempts, instructions: instructions)

    case prompt do
      {:ok, prompt} -> start(run, attempts, step, kind, prompt, instructions)
      {:error, message} -> stop(run, "failed", message)
    end
  end

  defp start(run, attempts, step, kind, prompt, instructions) do
    state = if kind == "program", do: "working", else: "starting"

    limit = if kind == "program", do: limit(run, step, instructions)

    case insert(run, attempts, step, kind, state: state, prompt: prompt || "", limit: limit) do
      {:ok, attempt} ->
        launch(run, attempts ++ [attempt], attempt, "start", attempt.prompt, instructions)

      # Another process was first, or the owner stopped the run.
      {:error, _} ->
        :ok
    end
  end

  # The longest time that a file gives to its program. Without one, it is the limit of Koba.
  defp limit(run, step, instructions) do
    step
    |> Steps.programs(files(run, instructions))
    |> Enum.map(& &1.limit)
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> nil end)
  end

  defp insert(run, attempts, step, kind, fields) do
    Repo.transaction(fn ->
      with %Run{} <- lock(run.id),
           {:ok, attempt} <- Attempts.start(run, attempts, step, kind, fields) do
        attempt
      else
        _ -> Repo.rollback(:exists)
      end
    end)
  end

  defp lock(id),
    do: Repo.one(from(r in Run, where: r.id == ^id and is_nil(r.finished_at), lock: "FOR UPDATE"))

  ## The questions of Koba

  defp parts(kind, run, last, step, text) do
    missing = List.first((last.proof || %{})["missing"] || [])
    data? = missing["reason"] == "destroys_data"

    {question, yes, reason} =
      case kind do
        :evidence ->
          {"May Koba do this action without the evidence?",
           %{
             "name" => "Do it",
             "result" => "Koba does this action one time, for exactly this commit.",
             "can_undo" => false
           }, "The evidence is not complete, so look at the change first."}

        # Koba never goes around a rule, so no answer permits this.
        :refused ->
          {"A rule does not permit step #{step}. What does Koba do now?",
           %{
             "name" => "Go on",
             "result" =>
               "Koba starts the step again. This helps only after a change of the rule, or of " <>
                 "the program in `.koba/steps/#{pad(step)}.md` on the default branch.",
             "can_undo" => true
           }, "Change the rule or the program first. Then this goes on, and it undoes nothing."}

        _ ->
          {"May Koba go on with step #{step}?",
           %{
             "name" => "Go on",
             "result" => "Koba tries again, and counts its limits from the start.",
             "can_undo" => true
           }, "Koba can correct more, and this undoes nothing."}
      end

    again =
      if missing["step"],
        do: [
          %{
            "name" => "Try again",
            "result" => "Koba goes back to step #{missing["step"]} to make the evidence.",
            "can_undo" => true
          }
        ],
        else: []

    stop = %{
      "name" => "Stop",
      "result" => "The agent stops. Its worktree stays.",
      "can_undo" => true
    }

    recommended =
      cond do
        kind != :evidence -> "Go on"
        again != [] and not data? -> "Try again"
        true -> "Stop"
      end

    %{
      "question" => question,
      "why_now" => short(text, 300),
      "facts" => [
        %{
          "text" => short(last.message || text, 200),
          "url" => "/tickets/#{run.repository}/#{run.number}"
        }
      ],
      "answers" => [yes] ++ again ++ [stop],
      "recommended" => %{"answer" => recommended, "reason" => reason},
      "waits" => "Step #{step} and all steps after it.",
      "continues" => "Nothing. Koba waits for your answer.",
      # Where Koba goes on when the answer is not a yes for the action itself.
      "again" => missing["step"]
    }
  end

  # Only the owner can do this step, so it has no session and no tab.
  defp owner(run, attempts, step, instructions) do
    with {:ok, attempt} <- insert(run, attempts, step, "owner", state: "waits") do
      Questions.ask_koba(
        run,
        attempt,
        "owner",
        step,
        owner_parts(run, attempts, step, instructions)
      )

      text = Attempts.label(attempts ++ [attempt], attempt)

      run
      |> Work.update(state: "waits", step: step, step_text: text, message: nil)
      |> Notice.stopped(:question)
    else
      _ -> :ok
    end
  end

  defp owner_parts(run, attempts, step, instructions) do
    url = "/tickets/#{run.repository}/#{run.number}"

    {question, facts} =
      if step == 15 do
        criteria = (Attempts.handoffs(attempts)[3] || %{})["criteria"] || []

        facts =
          for %{"owner" => true} = criterion <- criteria,
              do: "#{criterion["id"]}: #{criterion["text"]}"

        {"Did your test of these points pass?", facts}
      else
        texts = for %{steps: %{^step => file}} <- files(run, instructions), do: file.text
        texts = if texts == [], do: [Steps.get(run.repository, step).instructions], else: texts
        {"Did the store or the other person approve this?", texts}
      end

    %{
      "question" => question,
      "why_now" => short("Only you can do this step. #{Enum.join(facts, " ")}", 300),
      "facts" => for(fact <- facts, do: %{"text" => fact, "url" => url}),
      "answers" => [
        %{"name" => "Yes", "result" => "Koba goes on with the next step.", "can_undo" => true},
        %{"name" => "No", "result" => "Koba goes back to step 7.", "can_undo" => true}
      ],
      "recommended" => %{"answer" => "Yes", "reason" => "All checks of Koba passed until now."},
      "waits" => "Each step after step #{step}.",
      "continues" => "Nothing. Koba waits for your answer."
    }
  end

  defp pad(step), do: step |> to_string() |> String.pad_leading(2, "0")

  defp short(text, size) do
    text = text |> String.replace(~r/\s+/, " ") |> String.trim()
    if String.length(text) > size, do: String.slice(text, 0, size - 3) <> "...", else: text
  end

  @doc """
  Saves the answer of the owner. Gives `:go` when the run goes on, or `:stop`. A question of Koba also
  accepts other words, and then the next sessions get them.
  """
  def answer(question, answer) do
    Questions.answered([{question, answer}])
    run = Work.get(question.run_id)

    cond do
      question.reason == "koba:owner" ->
        test(question, answer)
        :go

      not Evidence.koba?(question) ->
        :go

      answer == "Stop" ->
        :stop

      true ->
        if answer not in Koba.Work.Question.names(question), do: words(run, answer)
        :go
    end
  end

  defp test(question, answer) do
    attempt = Repo.get(Attempt, question.attempt_id)
    now = DateTime.utc_now(:second)

    changes =
      if answer == "Yes",
        do: [
          state: "done",
          message: "The owner said yes.",
          handoff: %{"result" => "done", "summary" => "The owner said yes."}
        ],
        else: [
          state: "returned",
          message: "The owner said no. #{answer}",
          proof: %{
            "missing" => [
              %{
                "name" => "owner",
                "step" => 7,
                "text" => "The test of the owner failed. #{answer}"
              }
            ]
          }
        ]

    Attempts.update(attempt, [finished_at: now] ++ changes)
  end

  @doc "The next sessions get these words of the owner."
  def words(run, text), do: Work.update(run, prompt: String.trim("#{run.prompt}\n\n#{text}"))

  ## One attempt

  defp launch(run, attempts, attempt, how, prompt, instructions \\ nil) do
    label = Attempts.label(attempts, attempt)
    attempt = Attempts.update(attempt, watched_at: nil, quiet: 0)

    run =
      Work.update(run,
        state: if(attempt.state == "starting", do: "starting", else: "working"),
        step: attempt.step,
        step_text: label,
        message: nil,
        block: nil,
        events: []
      )

    case command(run, attempts, attempt, how, prompt, instructions) do
      {:ok, command} when run.place == "rex" -> tab(run, attempt, label, command)
      {:ok, command} -> headless(run, attempt, command)
      {:error, message} -> broken(run, attempt, message)
    end
  end

  # Nothing started, so a second try or a correction by Claude would not help.
  defp broken(run, attempt, message) do
    Attempts.update(attempt, Outcome.failed(message))
    stop(run, "failed", message)
  end

  defp command(run, attempts, %{kind: "program"} = attempt, _how, _prompt, instructions) do
    before = Enum.reject(attempts, &(&1.id == attempt.id))

    with {:ok, folder} <- Work.folder(run.repository),
         {:ok, instructions} <-
           if(instructions, do: {:ok, instructions}, else: Instructions.read(run.repository)) do
      branch = Workspace.default_branch(run.repository, folder)
      input = Evidence.input(run, attempt.step, before, branch, Work.acting(instructions))
      programs = programs(run, attempt.step, instructions)
      first = Evidence.first_base(before)
      {:ok, Work.program_command(run, attempt, branch, first, input, programs)}
    end
  end

  defp command(run, attempts, attempt, how, prompt, instructions) do
    options = [first_base: Evidence.first_base(attempts), instructions: instructions]
    Work.step_command(run, attempt, how, prompt, options)
  end

  # The first step can end before Rex gives the ID of its tab. So nobody reads the attempt before its
  # tab is in the database, and this looks at it directly after that.
  defp tab(run, attempt, label, command) do
    case Rex.tab(run, Work.label(run), label, command) do
      {:ok, session, window, block} -> opened(run, attempt, session, window, block)
      {:error, message} -> broken(run, attempt, message)
    end
  end

  defp opened(run, attempt, session, window, block) do
    attempt = Attempts.update(Repo.get(Attempt, attempt.id), window: window, block: block)
    finished_at = Work.get(run.id).finished_at

    # The owner can stop the run, or send it to another step, in this time.
    if finished_at || !Attempts.open?(attempt) do
      if Attempts.open?(attempt),
        do: Attempts.update(attempt, state: "stopped", finished_at: finished_at)

      Rex.close(%{run | session: session, block: block})
    else
      run |> Work.update(session: session, block: block) |> look(false)
    end

    :ok
  end

  defp headless(run, attempt, command) do
    work = fn ->
      # The time in the queue of the agents is not work.
      Attempts.update(attempt, watched_at: DateTime.utc_now(:second))
      if attempt.kind != "program", do: Work.update(run, state: "working")
      Command.run(command, timeout: whole(attempt) + 60, env: Work.environment())
    end

    # A program can wait for a person, so it takes no place from the agents.
    {output, status} = if attempt.kind == "program", do: work.(), else: Lanes.run("agents", work)
    cost(run, attempt, output)
    {attempt, now} = read(run, attempt)
    attempts = Attempts.list(run)

    cond do
      attempt.finished_at -> go(run)
      now == :remind -> launch(Work.get(run.id), attempts, attempt, "resume", @remind)
      attempt.resume_at -> rest(run, attempts, attempt)
      # The program still waits for a person.
      attempt.state == "waits" -> launch(Work.get(run.id), attempts, attempt, "start", "")
      status == 124 -> fail(run, attempt, too_long(whole(attempt)), true)
      true -> fail(run, attempt, last_words(output))
    end
  end

  # Claude has a limit now. The clock of the computer also goes on when it sleeps.
  defp rest(run, attempts, attempt) do
    left = DateTime.diff(attempt.resume_at, DateTime.utc_now())

    if left > 0 do
      receive do: (:never -> :ok), after: (:timer.seconds(min(left, 30)) -> :ok)
      rest(run, attempts, attempt)
    else
      attempt = Attempts.update(attempt, state: "working", resume_at: nil)
      launch(Work.get(run.id), attempts, attempt, "resume", @go_on)
    end
  end

  defp last_words(output) do
    case Work.result(output) do
      %{"result" => "" <> text} when text != "" -> text
      _ -> String.trim(String.slice(output, -500, 500) || output)
    end
  end

  defp cost(run, attempt, output) do
    cost = (Work.result(output) || %{})["total_cost_usd"] || 0

    if attempt.kind != "program" and cost > 0 do
      Repo.update_all(from(a in Attempt, where: a.id == ^attempt.id), inc: [cost: cost])
      Repo.update_all(from(r in Run, where: r.id == ^run.id), inc: [cost: cost])
    end
  end

  # The step failed, and `Next` says if Koba tries it again.
  defp fail(run, attempt, message, stuck? \\ false) do
    changes = Outcome.failed(message)
    proof = Map.put(attempt.proof || %{}, "stuck", true)
    Attempts.update(attempt, if(stuck?, do: Map.put(changes, :proof, proof), else: changes))
    go(run)
  end

  ## The watch

  # Counts the time of the open attempt, and says why Koba must end it, or nil. A look can come late,
  # because Koba was off or the computer was asleep, so one look counts at most a minute.
  defp watch(attempt, events) do
    now = DateTime.utc_now(:second)
    seconds = if attempt.watched_at, do: DateTime.diff(now, attempt.watched_at), else: 0
    seconds = seconds |> max(0) |> min(60)
    waits? = Events.waits_since(events) != nil
    quiet = if length(events) == attempt.watched, do: attempt.quiet + seconds, else: 0
    worked = if waits?, do: attempt.worked, else: attempt.worked + seconds
    looked = [watched_at: now, watched: length(events), quiet: quiet, worked: worked]
    # Another process can end the attempt now, and only these fields are of the watch.
    Repo.update_all(from(a in Attempt, where: a.id == ^attempt.id), set: looked)

    program? = attempt.kind == "program"
    tool = max(attempt.limit || 0, limits().tool)

    cond do
      worked >= whole(attempt) -> too_long(whole(attempt))
      program? and quiet >= tool -> "The program did not end in #{time(tool)}."
      program? -> nil
      quiet >= tool -> "One command did not end in #{time(tool)}."
      quiet < limits().silent or Events.busy?(events) -> nil
      true -> "Claude said nothing for #{time(limits().silent)}."
    end
  end

  defp events(run, attempt) do
    case Work.file(run, path(run, attempt)) do
      {:ok, text} -> Events.all(text)
      _ -> []
    end
  end

  defp whole(attempt), do: max(attempt.limit || 0, limits().attempt)
  defp too_long(seconds), do: "The step worked for #{time(seconds)}."

  defp time(seconds) when seconds >= 7200 and rem(seconds, 3600) == 0,
    do: "#{div(seconds, 3600)} hours"

  defp time(seconds) when seconds >= 120, do: "#{div(seconds, 60)} minutes"
  defp time(seconds), do: "#{seconds} seconds"

  # First the state, because the end of the program also writes lines. The next step starts only when
  # the old program ended, because both use the same worktree.
  defp stuck(run, attempt, reason) do
    message = "#{reason} Koba ended it."
    proof = Map.put(attempt.proof || %{}, "stuck", true)
    Attempts.update(attempt, Map.put(Outcome.failed(message), :proof, proof))

    case Rex.finish(run) do
      :ok ->
        go(run)

      {:error, error} ->
        text = "#{reason} Koba could not end its program. Close its tab, and then go on. #{error}"
        stop(run, "failed", text)
    end
  end

  @doc "A headless attempt did not end, and its process is gone. Its program needs 2 seconds to end."
  def ended(run, id, reason) do
    Process.sleep(2_500)
    attempt = Repo.get(Attempt, id)
    if Attempts.open?(attempt), do: fail(run, attempt, "#{reason} Koba ended it.", true)
  end

  # Another person must act, and nothing is wrong. The owner gets one notification.
  defp person(run, attempt, events) do
    since = Events.waits_since(events)

    if since && not attempt.told && System.os_time(:second) - since >= limits().person do
      attempt = Attempts.update(attempt, told: true)
      Work.update(Work.get(run.id), message: waits(attempt))
      text = "Step #{attempt.step} waits for another person for #{time(limits().person)}."
      Notice.show(run, text)
    end
  end

  defp waits(%{told: true} = attempt),
    do: "#{attempt.message} This waits for more than #{time(limits().person)}."

  defp waits(attempt), do: attempt.message

  ## What an attempt says

  @doc """
  Reads the new lines of the open attempt. On Rex, this also starts what comes next. `check?` also
  asks Rex if the tab still works.
  """
  def look(run, check?) do
    run = Work.get(run.id)
    attempt = run.finished_at == nil && run |> Attempts.list() |> Attempts.open()

    cond do
      run.finished_at -> :ok
      # Koba stopped between two steps, or another process starts the next one now.
      !attempt -> if run.place == "rex" and run.state != "waits", do: go(run), else: :ok
      attempt.kind == "owner" -> :ok
      run.place == "headless" -> show(run, attempt, check?)
      attempt.block == nil -> :ok
      true -> follow(run, attempt, check?)
    end
  end

  defp follow(run, attempt, check?) do
    {attempt, now} = read(run, attempt)

    cond do
      attempt.finished_at ->
        go(run)

      now == :remind ->
        with {:error, message} <- Rex.send_text(run, @remind) do
          # When Rex does not answer at all, the next look finds the missing handoff again.
          if Rex.state(run) == :unknown,
            do: Attempts.update(attempt, reminded: false, seen: 0),
            else: fail(run, attempt, message)
        end

      check? ->
        check(run, attempt)

      true ->
        :ok
    end
  end

  defp check(run, attempt) do
    state = Rex.state(run)
    attempt = answered(attempt, state)

    case state do
      :gone ->
        # A closed tab is a decision of the owner, and not an error of the step.
        Attempts.update(attempt, state: "stopped", finished_at: DateTime.utc_now(:second))
        text = "The tab of step #{attempt.step} is closed. Send a message to go on."
        stop(run, "ended", text)

      :ended ->
        # Its last line can come between the read and this question.
        {attempt, _} = read(run, attempt)

        if attempt.finished_at,
          do: go(run),
          else: fail(run, attempt, "The program of the tab ended without a result.")

      _ ->
        run = Work.get(run.id)
        age = DateTime.diff(DateTime.utc_now(), run.changed_at)

        # Claude Code asks for example if the owner trusts the repository, before the first hook.
        cond do
          state != :yes or run.state == "asks" ->
            :ok

          run.state == "starting" and age >= @quiet ->
            text = "The terminal asks something before the agent starts."
            run |> Work.update(state: "asks", message: text) |> Notice.stopped(:asks)

          attempt.resume_at ->
            turn(run, attempt)

          true ->
            events = events(run, attempt)

            if reason = watch(attempt, events),
              do: stuck(run, attempt, reason),
              else: person(run, attempt, events)
        end

        :ok
    end
  end

  # Koba does not know if the program works, so it only waits, and the watch counts nothing.
  defp answered(attempt, :unknown) do
    # The page also needs the time that goes by.
    Work.broadcast()

    if attempt.unanswered_at,
      do: attempt,
      else: Attempts.update(attempt, unanswered_at: DateTime.utc_now(:second))
  end

  defp answered(%{unanswered_at: nil} = attempt, _state), do: attempt

  defp answered(attempt, _state) do
    attempt = Attempts.update(attempt, unanswered_at: nil)
    Work.broadcast()
    attempt
  end

  @doc "If Rex does not answer for so long that the owner must know it."
  def unanswered?(%{unanswered_at: nil}), do: false

  def unanswered?(attempt),
    do: DateTime.diff(DateTime.utc_now(), attempt.unanswered_at) >= limits().rex

  # Claude had a limit, and it is over now. A menu of Claude Code can be open, and the first key closes
  # it. When Claude Code goes on by itself, its new line removes this time.
  defp turn(run, attempt) do
    if DateTime.compare(DateTime.utc_now(), attempt.resume_at) != :lt do
      with :ok <- Rex.send_key(run, "escape"),
           :ok <- Rex.send_text(run, @go_on) do
        Attempts.update(attempt, state: "working", resume_at: nil, watched_at: nil, quiet: 0)
        Work.update(run, message: nil)
      end
    end
  end

  # The process that waits for the program reads its end. This is for the page and for the watch.
  defp show(run, attempt, check?) do
    if check? and attempt.watched_at != nil and attempt.resume_at == nil do
      events = events(run, attempt)

      if reason = watch(attempt, events),
        do: Server.stuck(run, attempt, reason),
        else: person(run, attempt, events)
    end

    with {:ok, text} <- Work.file(run, path(run, attempt)),
         {:ok, changes, _now} <- outcome(text, %{attempt | seen: 0}, run) do
      waits = if changes[:state] == "waits", do: waits(Map.merge(attempt, changes))

      if changes.events != run.events,
        do: Work.update(run, events: changes.events, message: waits)
    end

    :ok
  end

  defp outcome(text, attempt, run) do
    case Outcome.read(text, attempt, run.place) do
      nil -> :nothing
      {changes, now} -> {:ok, changes, now}
    end
  end

  # Gives the attempt as it is now, and what is necessary. Two reads can have the same lines, so the
  # second one waits, and then finds nothing new.
  defp read(run, attempt) do
    with {:ok, text} <- Work.file(run, path(run, attempt)),
         {:ok, {%Attempt{} = attempt, now}} <-
           Repo.transaction(fn -> save(run.id, attempt.id, text) end) do
      Work.broadcast()
      # After the transaction, because this can start a program.
      if now == :asks, do: Notice.stopped(Work.get(run.id), :asks)
      if attempt.state == "stopped", do: Notice.stopped(Work.get(run.id), :failed)
      {attempt, now}
    else
      _ -> {Repo.get(Attempt, attempt.id), nil}
    end
  end

  defp save(run_id, id, text) do
    run = lock(run_id)
    attempt = Repo.get(Attempt, id)

    with %Run{} <- run,
         true <- Attempts.open?(attempt),
         {:ok, changes, now} <- outcome(text, attempt, run) do
      attempt = Attempts.update(attempt, changes)
      if attempt.finished_at && attempt.handoff, do: keep(run, attempt)

      Work.save(run,
        # `waits` of an attempt is for another person, and not for the owner.
        state:
          cond do
            now == :asks -> "asks"
            attempt.state == "stopped" -> "failed"
            attempt.state == "starting" -> "starting"
            true -> "working"
          end,
        events: attempt.events,
        # Only the owner can correct the reason, for example a sign-in that ended.
        finished_at: if(attempt.state == "stopped", do: attempt.finished_at),
        message: if(now == :asks or attempt.state in ~w(waits stopped), do: waits(attempt))
      )

      {attempt, now}
    end
  end

  defp keep(run, attempt) do
    for decision <- attempt.handoff["decisions"] || [] do
      Repo.insert!(%Decision{
        run_id: run.id,
        attempt_id: attempt.id,
        text: decision["text"],
        reason: decision["reason"],
        options: decision["options"] || [],
        evidence: decision["evidence"] || []
      })
    end

    Questions.ask(run, attempt, attempt.handoff["questions"] || [])
  end

  defp path(run, attempt), do: ".koba/runs/#{run.id}/#{attempt.id}/events.jsonl"

  ## A stop, and a new start of Koba

  defp stop(run, state, message) do
    run =
      Work.update(run, state: state, message: message, finished_at: DateTime.utc_now(:second))

    # The owner closed the tab, and knows it.
    if state == "failed", do: Notice.stopped(run, :failed), else: :ok
  end

  @doc "Ends the program of the open attempt. The tabs of the other steps stay."
  def halt(run) do
    attempt = run |> Attempts.list() |> Attempts.open()

    result =
      if (run.place == "rex" and attempt) && attempt.block, do: Rex.close(run), else: :ok

    gone? = match?({:error, _}, result) and elem(result, 1) =~ "not found"

    if result == :ok or gone? do
      now = DateTime.utc_now(:second)
      if attempt, do: Attempts.update(attempt, state: "stopped", finished_at: now)
      :ok
    else
      result
    end
  end

  @doc """
  Goes on after a new start of Koba. A headless program ended with Koba, so its attempt starts again:
  a session continues its conversation, and an action first looks if it is already done.
  """
  def resume(run) do
    run = Work.get(run.id)
    attempts = Attempts.list(run)
    attempt = Attempts.open(attempts)

    cond do
      run.finished_at -> :ok
      attempt == nil -> if run.state != "waits", do: go(run), else: :ok
      attempt.kind == "owner" -> :ok
      run.place == "rex" and attempt.block != nil -> :ok
      run.place == "rex" -> find(run, attempts, attempt)
      true -> again(run, attempts, attempt)
    end
  end

  # Koba ended between the start of the tab and the note about it.
  defp find(run, attempts, attempt) do
    case Rex.find_tab(run, Attempts.label(attempts, attempt)) do
      {window, block} -> opened(run, attempt, run.session, window, block)
      nil -> launch(run, attempts, attempt, "start", attempt.prompt)
    end
  end

  defp again(run, attempts, attempt) do
    {attempt, _} = read(run, attempt)

    cond do
      attempt.finished_at -> go(run)
      attempt.kind == "program" -> launch(run, attempts, attempt, "start", "")
      attempt.resume_at -> rest(run, attempts, attempt)
      Work.talked?(attempt) -> launch(run, attempts, attempt, "resume", @again)
      true -> launch(run, attempts, attempt, "start", attempt.prompt)
    end
  end

  @doc "An error of Koba itself. The attempt on Rex goes on, and the page shows the error."
  def crashed(run) do
    run = Work.get(run.id)
    attempt = run |> Attempts.list() |> Attempts.open()

    if run.finished_at == nil and (run.place == "headless" or attempt == nil) do
      message = "Koba could not go on with this ticket. Send a message to try again."
      if attempt, do: Attempts.update(attempt, Outcome.failed(message))
      stop(run, "failed", message)
    end
  end
end
