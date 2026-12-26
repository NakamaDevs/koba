defmodule Koba.WatchTest do
  @moduledoc "No step waits without an end. See `docs/specs/k23-steps-to-the-end.md`."
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.{Repo, Work}
  alias Koba.Work.{Attempts, Questions, Runner}

  @moduletag timeout: 120_000

  setup do
    root = agents!()
    test = self()

    Application.put_env(:koba, :notify, fn title, text -> send(test, {:notified, title, text}) end)

    on_exit(fn ->
      Application.delete_env(:koba, :work_limits)
      Application.put_env(:koba, :notify, false)
    end)

    %{root: root}
  end

  defp limits(changes), do: Application.put_env(:koba, :work_limits, changes)

  defp start!(place, step \\ 2) do
    ticket = %{
      repository: "example/repo",
      number: 7,
      title: "Secret title",
      url: "https://example.test/7",
      work: [],
      parts: [],
      step: nil
    }

    options = %{"place" => place, "mode" => "steps", "step" => to_string(step)}
    {:ok, run} = Work.start(ticket, options)
    run
  end

  # The lines of a turn that does not end, for the next turns of the false `claude`.
  defp hang!(root, turns) do
    for {lines, number} <- Enum.with_index(turns),
        do: File.write!(Path.join(root, "hang.#{number}"), Enum.map(lines, &(json(&1) <> "\n")))
  end

  defp json(line), do: Jason.encode!(line)
  defp hook(name, more), do: Map.put(more, :hook_event_name, name)
  defp error(name, text), do: hook("StopFailure", %{error: name, last_assistant_message: text})
  defp tool(name, id), do: hook(name, %{tool_name: "Bash", tool_use_id: id})
  defp attempts(run), do: Attempts.list(run)
  defp turns(root), do: root |> read("turns") |> String.split() |> length()
  defp failed(run), do: Enum.filter(attempts(run), &(&1.state == "failed"))
  defp asks?(run), do: run.state == "waits" and Questions.open(run) != []

  # Looks for this time, and the state must stay.
  defp stays(run, looks \\ 45) do
    for _ <- 1..looks do
      look()
      Process.sleep(50)
    end

    attempts(run)
  end

  for place <- ~w(rex headless) do
    test "K23-AC37 a silent session starts one more time, and then Koba asks, #{place}",
         context do
      # The start of the program is a part of this time.
      limits(%{silent: 3})
      hang!(context.root, [[], []])
      run = start!(unquote(place))
      run = look_for(run.id, &asks?/1, 400)
      assert [first, second] = attempts(run)
      assert {first.step, second.step} == {2, 2}
      assert first.message == "Claude said nothing for 3 seconds. Koba ended it."
      assert run.message =~ "did not end two times"

      if unquote(place) == "headless" do
        pid = String.trim(read(context.root, "pid"))
        assert {_, 1} = System.cmd("kill", ["-0", pid], stderr_to_stdout: true)
      else
        # The tab stays readable.
        refute read(context.root, "rex.log") =~ "block close"
        assert read(context.root, "rex.log") =~ "ctrl+c"
      end
    end

    test "K23-AC38 an open tool has more time than a silent session, #{place}", context do
      limits(%{silent: 1, tool: 5})
      hang!(context.root, [[tool("PreToolUse", "a")]])
      run = start!(unquote(place))
      wait_until(fn -> File.exists?(Path.join(context.root, "hung")) end)
      assert [%{finished_at: nil}] = stays(run)
      look_for(run.id, fn run -> failed(run) != [] end, 400)
      assert [%{message: "One command did not end in 5 seconds." <> _}] = failed(run)
    end

    test "K23-AC40 a usage limit waits for its reset, and then goes on, #{place}", context do
      # The time of the text has a minute more, and it is over at the start of the next minute.
      hang!(context.root, [
        [error("rate_limit", "You've hit your session limit · resets #{soon()}")]
      ])

      File.write!(Path.join(context.root, "exits"), "")
      run = start!(unquote(place))

      look_for(run.id, fn run -> match?([%{resume_at: %DateTime{}}], attempts(run)) end)
      # The run that the condition got can be from before this change.
      run = Work.get(run.id)
      [attempt] = attempts(run)
      assert run.message =~ "hit your session limit"
      assert run.message =~ "Koba goes on after this time"
      assert DateTime.diff(attempt.resume_at, DateTime.utc_now()) in 1..180
      limits(%{silent: 0, tool: 0, attempt: 0})
      assert [%{state: "waits"}] = stays(run, 10)
      assert turns(context.root) == 1

      if unquote(place) == "rex" do
        limits(%{})
        Attempts.update(attempt, resume_at: DateTime.utc_now(:second))
        look_for(run.id, fn run -> match?([%{resume_at: nil}], attempts(run)) end)
        assert read(context.root, "rex.log") =~ "Claude works again"
        assert failed(run) == []
      end
    end

    test "K23-AC41 a sign-in that ended stops the run with one text, #{place}", context do
      hang!(context.root, [[error("authentication_failed", "Please run /login")]])
      File.write!(Path.join(context.root, "exits"), "")
      run = start!(unquote(place))
      run = look_for(run.id, & &1.finished_at)
      assert run.state == "failed"
      assert run.message =~ "`claude auth login`"
      assert [%{state: "stopped"}] = attempts(run)
      assert turns(context.root) == 1
      :ok = Work.say(run, nil, "Go on")
      # A look between the message and the new attempt changes nothing.
      Koba.Work.Runner.look(run, true)
      look_for(run.id, fn run -> length(attempts(run)) > 1 end)
      assert %{step: 2} = Enum.at(attempts(run), 1)
    end
  end

  defp soon do
    {:ok, time} = DateTime.now("Etc/UTC")
    time = DateTime.add(time, 60, :second)
    Calendar.strftime(time, "%-I:%M%P (UTC)")
  end

  test "K23-AC40 a headless session goes on by itself after the limit", %{root: root} do
    at = System.os_time(:second) - 120
    line = %{event: "result", error: "rate_limit", text: "limit", at: at, resets: at + 62}
    # This line comes directly, because a text has no seconds.
    hang!(root, [[error("server_error", "API Error: 529 Overloaded")]])
    File.write!(Path.join(root, "exits"), "")
    run = start!("headless")
    look_for(run.id, fn run -> match?([%{resume_at: %DateTime{}}], attempts(run)) end)
    assert Work.get(run.id).message =~ "tries again in 5 minutes"
    GenServer.stop(Koba.Work.Server)
    [attempt] = attempts(run)
    file = Path.join(root, "home/.koba/runs/#{run.id}/#{attempt.id}/events.jsonl")
    File.write!(file, json(line) <> "\n", [:append])
    Attempts.update(attempt, resume_at: DateTime.utc_now(:second))
    Repo.get!(Work.Run, run.id)
    wait_until(fn -> Process.whereis(Koba.Work.Server) != nil end)
    File.rm!(Path.join(root, "exits"))
    look_for(run.id, fn run -> hd(attempts(run)).state == "done" end)
    assert read(root, "prompt.2") =~ "Claude works again"
    assert hd(attempts(run)).attempt == 1
  end

  test "K23-AC42 a turn that ends while a command works in the background", %{root: root} do
    background = hook("Stop", %{background_tasks: [%{id: "b", type: "shell", status: "running"}]})
    limits(%{silent: 1, tool: 5})
    hang!(root, [[background]])
    run = start!("rex")
    assert [%{state: "working", reminded: false}] = stays(run)
    refute read(root, "rex.log") =~ "Koba has no handoff of this step"

    # The end of the command starts the next turn, and the program ends without a result.
    [attempt] = attempts(run)
    folder = Path.join(root, "home/.koba/runs/#{run.id}/#{attempt.id}")
    File.write!(Path.join(folder, "result.json"), json(%{text: "Done"}))

    System.cmd("perl", [Path.join(folder, "event.pl"), "result", Path.join(folder, "result.json")])

    look_for(run.id, fn run -> hd(attempts(run)).reminded end)
    assert read(root, "rex.log") =~ "Koba has no handoff of this step"
  end

  defp program!(root, name, text) do
    path = Path.join(root, "bin/#{name}")
    File.write!(path, "#!/bin/sh\n" <> text)
    File.chmod!(path, 0o755)
  end

  test "K23-AC39 a program that hangs starts one more time, and no session corrects it",
       %{root: root} do
    # The start of the program is a part of this time.
    limits(%{tool: 3})
    program!(root, "slow", "echo x >> '#{root}/slow.log'; exec sleep 1000")
    instructions!(root, %{".koba/steps/02.md" => "Program: slow"})
    run = start!("headless")
    run = look_for(run.id, &asks?/1, 600)
    assert [%{kind: "program"}, %{kind: "program"}] = attempts(run)
    assert hd(attempts(run)).message =~ "The program did not end in 3 seconds."
    assert read(root, "slow.log") == "x\nx\n"
  end

  test "K23-AC39 a repository gives a program more time", %{root: root} do
    limits(%{tool: 1, attempt: 1})
    program!(root, "slow", "sleep 4")
    instructions!(root, %{".koba/steps/02.md" => "Program: slow\nLimit: 5 minutes\n"})
    run = start!("headless")
    look_for(run.id, fn run -> match?([%{state: "done"} | _], attempts(run)) end, 400)
    assert %{kind: "program", limit: 300} = hd(attempts(run))
  end

  test "K23-AC39 one attempt has a limit, also when it writes lines", %{root: root} do
    limits(%{attempt: 1})
    hang!(root, [[tool("PreToolUse", "a")]])
    run = start!("rex")
    look_for(run.id, fn run -> failed(run) != [] end)
    assert [%{message: "The step worked for 1 seconds." <> _}] = failed(run)
  end

  test "K23-AC43 a program that waits for a person is not stuck, and tells it one time",
       context do
    limits(%{attempt: 3, person: 4})
    program!(context.root, "holdon", "echo 'Pull request 5 waits'; exit 10")
    instructions!(context.root, %{".koba/steps/02.md" => "Program: holdon"})
    Application.put_env(:koba, :work_environment, [{"KOBA_PAUSE", "1"} | environment()])
    run = start!("headless")
    look_for(run.id, &((&1.message || "") =~ "waits for more than 4 seconds"), 400)
    stays(run, 60)
    assert [%{finished_at: nil, told: true}] = attempts(run)
    assert_receive {:notified, "Koba: example/repo 7", text}
    refute text =~ "title"
    refute_received {:notified, _, _}
    assert :ok = Work.stop(run)
  end

  test "K23-AC46 Rex does not answer, and the step goes on when it is back", %{root: root} do
    hang!(root, [[]])
    run = start!("rex")
    wait_until(fn -> File.exists?(Path.join(root, "hung")) end)
    touch!(root, "lost")
    look_for(run.id, fn run -> hd(attempts(run)).unanswered_at != nil end)
    refute Runner.unanswered?(hd(attempts(run)))
    # Koba does not know what the program does, so this time is not a part of the limits.
    limits(%{silent: 1, attempt: 1, rex: 1})
    assert [%{finished_at: nil} = attempt] = stays(run)
    assert Runner.unanswered?(attempt)

    limits(%{})
    File.rm!(Path.join(root, "lost"))
    look_for(run.id, fn run -> hd(attempts(run)).unanswered_at == nil end)
    assert [%{state: "working"}] = attempts(run)
    refute_received {:notified, _, _}
  end

  test "K23-AC46 a missing handoff waits until Rex is back", %{root: root} do
    for name <- ~w(mute lost deaf), do: touch!(root, name)
    run = start!("rex")
    # Rex refuses the first request for the handoff.
    log = Path.join(root, "rex.log")
    wait_until(fn -> File.exists?(log) and File.read!(log) =~ ~r/^send -s/m end)
    assert [%{finished_at: nil}] = stays(run, 20)
    for name <- ~w(lost deaf), do: File.rm!(Path.join(root, name))
    look_for(run.id, fn run -> hd(attempts(run)).reminded end)
    assert [%{finished_at: nil}] = attempts(run)
  end

  # The stop gives this text one time, also after more looks.
  defp told(run, text) do
    assert_receive {:notified, "Koba: example/repo 7", ^text}, 5_000
    stays(run, 20)
    refute_received {:notified, _, _}
  end

  test "K23-AC47 one notification when the run needs an answer", %{root: root} do
    program!(root, "refuse", "echo 'Secret title: a rule'; exit 13")
    instructions!(root, %{".koba/steps/02.md" => "Program: refuse"})
    run = start!("headless")
    look_for(run.id, &asks?/1)
    told(run, "Step 2 needs your answer.")

    # The same question after another try is a new stop.
    [question] = Questions.open(run)
    :ok = Work.answer(question.id, "Go on")
    told(run, "Step 2 needs your answer.")
  end

  for place <- ~w(rex headless) do
    test "K23-AC53 without the trust of the owner no session starts, #{place}", %{root: root} do
      File.rm!(Path.join(root, "home/.claude.json"))
      run = start!(unquote(place))
      run = look_for(run.id, & &1.finished_at)
      assert run.message =~ "Run `claude` one time in #{Path.join(root, "workspace/repo")}"
      assert [%{state: "stopped"}] = attempts(run)
      refute File.exists?(Path.join(root, "turns"))
      told(run, "Step 2 stopped with an error.")

      trust = %{projects: %{Path.join(root, "workspace/repo") => %{hasTrustDialogAccepted: true}}}
      File.write!(Path.join(root, "home/.claude.json"), json(trust))
      :ok = Work.say(run, nil, "Go on")
      look_for(run.id, fn run -> Enum.any?(attempts(run), &(&1.state == "done")) end)
    end
  end

  test "K23-AC47 one notification when the run failed, and when it is done", %{root: root} do
    touch!(root, "refuse")
    run = start!("rex")
    look_for(run.id, & &1.finished_at)
    told(run, "Step 2 stopped with an error.")

    File.rm!(Path.join(root, "refuse"))
    :ok = Work.say(run, "20", nil)
    look_for(run.id, &(&1.state == "waits" and &1.step == 20))
    told(run, "All steps are done.")
  end

  test "K23-AC47 the owner stops a run, and needs no notification", %{root: root} do
    hang!(root, [[]])
    run = start!("rex")
    wait_until(fn -> File.exists?(Path.join(root, "hung")) end)
    look_for(run.id, &(&1.block != nil))
    :ok = Work.stop(run)
    stays(run, 10)
    refute_received {:notified, _, _}
  end

  test "K23-AC47 the configuration turns all notifications off" do
    Application.put_env(:koba, :notify, false)
    assert Koba.Tasks.Watcher.tell("Koba", "Synthetic") == :off
  end

  test "K23-AC48 the run knows from its start that the repository has no checks", %{root: root} do
    hang!(root, [[]])
    run = start!("rex")
    assert look_for(run.id, &(&1.step == 2)).unchecked
    Work.stop(run)

    Repo.insert!(%Koba.Tasks.Catalog{
      repository: "Example/repo",
      tasks: [%{"name" => "checks", "code" => "", "depends" => []}]
    })

    hang!(root, [[]])
    :ok = Work.say(run, nil, "Go on")
    look_for(run.id, &(not &1.unchecked))
  end

  defp touch!(root, name), do: File.write!(Path.join(root, name), "")
  defp environment, do: Application.get_env(:koba, :work_environment)
end
