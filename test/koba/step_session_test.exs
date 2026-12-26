defmodule Koba.StepSessionTest do
  @moduledoc "The small Claude session of one step. See `docs/specs/k23-steps-to-the-end.md`."
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.{Command, Repo, Work}
  alias Koba.Work.{Attempt, Attempts, Handoff, Run}

  setup do
    %{root: agents!()}
  end

  defp run!(changes \\ %{}) do
    now = DateTime.utc_now(:second)

    %Run{
      id: Ecto.UUID.generate(),
      repository: "example/repo",
      number: "7",
      title: "Search all links",
      place: "headless",
      mode: "steps",
      clone: "",
      folder: ".worktrees/GH-7-search",
      branch: "feat/GH-7-search",
      started_at: now,
      changed_at: now
    }
    |> struct(changes)
    |> Repo.insert!()
  end

  defp attempt(step, state, changes \\ %{}),
    do: struct(%Attempt{step: step, attempt: 1, kind: "claude", state: state}, changes)

  defp handoff(changes), do: Map.merge(%{"result" => "done", "summary" => "Good"}, changes)

  # Starts the attempt as Koba does it, and gives its folder.
  defp start!(root, step, changes \\ %{}, how \\ "start") do
    run = run!(Map.put(changes, :clone, Path.join(root, "workspace/repo")))
    {:ok, attempt} = Attempts.start(run, [], step, "claude")
    {:ok, command} = Work.step_command(run, attempt, how, "Do the step")
    {output, status} = Command.run(command, env: Work.environment())
    folder = Path.join(root, "home/.koba/runs/#{run.id}/#{attempt.id}")
    %{run: run, attempt: attempt, folder: folder, output: output, status: status}
  end

  defp hook(folder, event, tool, input) do
    file = Path.join(folder, "input-#{System.unique_integer([:positive])}.json")
    data = %{hook_event_name: event, tool_name: tool, tool_input: input}
    File.write!(file, Jason.encode!(data))
    {answer, 0} = Command.run(["perl", Path.join(folder, "event.pl")], input: file)
    if answer != "", do: Jason.decode!(answer)["hookSpecificOutput"]
  end

  describe "the prompt of a step" do
    test "K23-AC2 has only this step and the parts that it needs", %{root: root} do
      instructions!(root, %{
        ".koba/steps/07.md" => "Program: mise run code\nUse the red file.",
        ".koba/steps/09.md" => "Use the blue file."
      })

      criteria = [%{"id" => "K1-AC1", "text" => "It finds a link"}]

      decisions = [
        %{"text" => "Use CSV", "reason" => "SECRET REASON", "options" => ["JSON"]}
      ]

      attempts = [
        attempt(1, "done", %{handoff: handoff(%{"summary" => "ONLY FOR STEP 2"})}),
        attempt(3, "done", %{
          handoff: handoff(%{"criteria" => criteria, "decisions" => decisions})
        })
      ]

      run = run!(%{prompt: "Be quick"})
      {:ok, prompt} = Work.step_prompt(run, 7, attempts)

      assert prompt =~ "Do only step 7 of 20, Tests and code, for ticket #7 of example/repo"
      assert prompt =~ "Write a test that fails"
      assert prompt =~ "Use the red file."
      assert prompt =~ "K1-AC1"
      assert prompt =~ "Use CSV"
      assert prompt =~ "- Step 5: missing"
      assert prompt =~ "The owner says:\nBe quick"
      assert prompt =~ "Do not commit."

      refute prompt =~ "Use the blue file."
      refute prompt =~ "mise run code"
      refute prompt =~ "ONLY FOR STEP 2"
      refute prompt =~ "SECRET REASON"
      refute prompt =~ "Read the ticket and its comments first"
    end

    test "K23-AC16 tells the agent to decide, and has the four reasons" do
      {:ok, prompt} = Work.step_prompt(run!(), 3, [])
      assert prompt =~ "Decide by yourself."
      for reason <- Handoff.reasons(), do: assert(prompt =~ "`#{reason}`")
      assert prompt =~ "Read the ticket and its comments first"
    end

    test "each example of a handoff is right" do
      {:ok, prompt} = Work.step_prompt(run!(), 7, [])
      [example] = Regex.run(~r/^\{"result".*?\}\]\}$/ms, prompt)
      assert {:ok, %{"questions" => [%{"needed_step" => 7}]}} = Handoff.parse(example, 7)
    end

    test "K23-AC10 names the missing condition until the step is done" do
      missing = [%{"name" => "criteria", "step" => 7, "text" => "No evidence for K1-AC2"}]

      attempts = [
        attempt(7, "done", %{handoff: handoff(%{})}),
        attempt(12, "returned", %{kind: "program", proof: %{"missing" => missing}})
      ]

      run = run!()
      {:ok, prompt} = Work.step_prompt(run, 7, attempts)
      assert prompt =~ "this is missing: No evidence for K1-AC2"

      {:ok, prompt} = Work.step_prompt(run, 10, attempts)
      refute prompt =~ "this is missing"

      # A session that broke did not answer it.
      {:ok, prompt} = Work.step_prompt(run, 7, attempts ++ [attempt(7, "failed")])
      assert prompt =~ "No evidence for K1-AC2"

      {:ok, prompt} = Work.step_prompt(run, 7, attempts ++ [attempt(7, "done")])
      refute prompt =~ "No evidence for K1-AC2"
    end

    test "says why a program gave the step to Claude" do
      given = attempt(8, "handed_over", %{kind: "program", message: "No step names a.txt"})
      {:ok, prompt} = Work.step_prompt(run!(), 8, [given])
      assert prompt =~ "The program of this step could not do it: No step names a.txt"
      assert prompt =~ "Commit your changes"
    end

    test "K23-AC23 a file that Koba refuses gives its name", %{root: root} do
      instructions!(root, %{".koba/steps/07.md" => String.duplicate("a", 4_001)})
      assert {:error, text} = Work.step_prompt(run!(), 7, [])
      assert text =~ ".koba/steps/07.md is too long"
    end
  end

  test "K23-AC6 a correction gets only the failure and what it needs", %{root: root} do
    instructions!(root, %{".koba/steps/09.md" => "Program: mise run verify\nCheck the page."})

    result = %{
      "status" => 2,
      "output" => "1 test failed\n```\nlink_test.exs",
      "programs" => [%{"program" => "mise run verify", "status" => 2}]
    }

    attempts = [
      attempt(2, "done", %{handoff: handoff(%{"summary" => "NOT NEEDED"})}),
      attempt(7, "done", %{handoff: handoff(%{"files" => ["lib/link.ex"]})}),
      attempt(9, "failed", %{kind: "program", message: "It ended with 2", proof: result})
    ]

    {:ok, prompt} = Work.fix_prompt(run!(), attempts)
    assert prompt =~ "Correct a failure in step 9 of 20, Local checks"
    assert prompt =~ "`mise run verify`"
    assert prompt =~ "The status of the last one: 2."
    assert prompt =~ "    1 test failed\n    ```\n    link_test.exs"
    assert prompt =~ "The files of this ticket: lib/link.ex."
    assert prompt =~ "Check the page."
    assert prompt =~ "Commit your changes"
    refute prompt =~ "NOT NEEDED"
  end

  test "a failed attempt and a correction are not the handoff of their step" do
    attempts = [
      attempt(9, "done", %{handoff: %{"summary" => "right"}}),
      attempt(9, "done", %{attempt: 2, kind: "fix", handoff: %{"summary" => "fix"}}),
      attempt(9, "failed", %{attempt: 3, handoff: %{"summary" => "failed"}}),
      attempt(7, "done", %{old: true, handoff: %{"summary" => "old"}})
    ]

    assert Attempts.handoffs(attempts) == %{9 => %{"summary" => "right"}}
  end

  test "K23-AC2 an attempt has its own folder and conversation", %{root: root} do
    started = start!(root, 7)
    assert started.status == 0, started.output

    args = read(root, "claude.args")
    assert args =~ "--session-id\n#{started.attempt.id}\n"
    assert args =~ "--settings\n#{started.folder}/settings.json\n"
    assert read(root, "claude.folder") =~ "/#{started.run.folder}\n"

    prompt = read(root, "claude.prompt")
    assert prompt =~ "Do the step"
    assert prompt =~ "#{started.folder}/handoff FILE"
    refute prompt =~ "/ask FILE"

    assert File.read!(Path.join(started.folder, "step-number")) == "7\n"
    refute File.exists?(Path.join(started.folder, "ask"))
    refute File.exists?(Path.join(Path.dirname(started.folder), "events.jsonl"))
    assert File.read!(Path.join(started.folder, "events.jsonl")) =~ "UserPromptSubmit"
    assert File.read!(Path.join(started.folder, "koba")) =~ " #{started.run.id}\n"
  end

  test "the program of the attempt takes the handoff of its step", %{root: root} do
    for {step, right?} <- [{10, true}, {7, false}] do
      %{folder: folder} = start!(root, step, %{number: "#{step}"})
      file = Path.join(root, "handoff.json")
      File.write!(file, Jason.encode!(%{result: "changes_needed", summary: "One defect"}))
      {output, status} = Command.run([Path.join(folder, "handoff"), file])
      assert status == 0 == right?, output
      assert output =~ "Koba has the handoff" == right?
    end
  end

  test "only steps 1 to 3 get the file of the ticket", %{root: root} do
    for {step, named?} <- [{3, true}, {7, false}] do
      run = run!(%{number: "#{step}", clone: Path.join(root, "workspace/repo")})
      folder = Path.join(root, "home/.koba/runs/#{run.id}")
      File.mkdir_p!(folder)
      File.write!(Path.join(folder, "ticket.md"), "# The ticket")
      {:ok, attempt} = Attempts.start(run, [], step, "claude")
      {:ok, command} = Work.step_command(run, attempt, "start", "Do the step")
      assert {_, 0} = Command.run(command, env: Work.environment())
      assert read(root, "claude.prompt") =~ "#{folder}/ticket.md" == named?
    end
  end

  test "a message continues the conversation of the attempt", %{root: root} do
    first = start!(root, 7)
    {:ok, command} = Work.step_command(first.run, first.attempt, "resume", "Give the handoff")
    assert {_, 0} = Command.run(command, env: Work.environment())
    assert read(root, "claude.args") =~ "--resume\n#{first.attempt.id}\n"
    assert read(root, "claude.prompt") =~ ~r/\AGive the handoff\s*\z/
  end

  describe "K23-AC15 Claude cannot act" do
    setup %{root: root} do
      instructions!(root, %{
        ".koba/steps/12.md" => "Program: koba:push-main",
        ".koba/steps/17.md" => "Program: ./scripts/ship.sh --all",
        "apps/web/.koba/steps/17.md" => "Program: mise run deploy:web"
      })

      :ok
    end

    test "the settings refuse in both places", %{root: root} do
      for place <- ~w(headless rex) do
        # An old permission to push does not count here.
        started = start!(root, 7, %{place: place, may_push: true, number: place})
        assert started.status == 0, started.output
        settings = started.folder |> Path.join("settings.json") |> File.read!() |> Jason.decode!()
        permissions = settings["permissions"]
        assert Map.keys(permissions) == ~w(allow deny)
        assert permissions["allow"] == ["Bash(#{started.folder}/handoff:*)"]

        for rule <- [
              "Bash(git push:*)",
              "Bash(gh pr merge:*)",
              "Bash(gh pr create:*)",
              "Bash(gh release create:*)",
              "Bash(rex:*)",
              "Bash(./scripts/ship.sh --all:*)",
              "Bash(mise run deploy:web:*)",
              "AskUserQuestion"
            ],
            do: assert(rule in permissions["deny"], rule)

        refute inspect(permissions) =~ "koba:push-main"
      end
    end

    test "the hook refuses each way to write the command", %{root: root} do
      %{folder: folder} = start!(root, 7)

      refused = [
        "git push",
        "cd app && git -C \"a b\" -c x=y push origin main",
        "sh -c 'git push'",
        "gh pr -R example/repo merge 1",
        "gh release create v1",
        "gh workflow run deploy.yml",
        "gh api -X PUT repos/example/repo/pulls/1/merge",
        "rex new x",
        "true; /opt/bin/rex ls",
        "scripts/ship.sh --all",
        "sh ./scripts/ship.sh   --all --now",
        "cd apps/web && mise run deploy:web"
      ]

      permitted = [
        "git status && git log --oneline",
        "git stash list",
        "gh release view v1",
        "gh pr view 1",
        "gh api repos/example/repo/pulls/1",
        "cat lib/koba/work/rex.ex",
        "git add scripts/ship.sh",
        "mise run deploy:web-docs",
        "mix test"
      ]

      # Each call starts a program, so some of them run at the same time.
      answers =
        (refused ++ permitted)
        |> Task.async_stream(
          &{&1, hook(folder, "PreToolUse", "Bash", %{command: &1})["permissionDecision"]},
          max_concurrency: 4,
          timeout: :infinity
        )
        |> Enum.map(fn {:ok, answer} -> answer end)

      assert for({command, "deny"} <- answers, do: command) == refused

      for tool <- ~w(mcp__github__merge_pull_request mcp__github__push_files AskUserQuestion),
          do: assert(hook(folder, "PreToolUse", tool, %{})["permissionDecision"] == "deny")

      refute hook(folder, "PreToolUse", "mcp__github__pull_request_read", %{})

      # A refused question does not say that the agent waits for the owner.
      events = File.read!(Path.join(folder, "events.jsonl"))
      lines = events |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
      asked = Enum.filter(lines, &(&1["tool"] == "AskUserQuestion"))
      assert Enum.map(asked, & &1["event"]) == ["refused"]
      refute events =~ "ship.sh"
    end

    test "no question of Claude Code waits in the terminal", %{root: root} do
      %{folder: folder} = start!(root, 7, %{place: "rex"})

      for {tool, input} <- [
            {"Bash", %{command: "git push"}},
            {"AskUserQuestion", %{}},
            {"ExitPlanMode", %{}}
          ] do
        answer = hook(folder, "PermissionRequest", tool, input)
        assert answer["decision"]["behavior"] == "deny"
      end
    end
  end

  test "K23-AC26 an old run keeps its conversation and its rules", %{root: root} do
    ticket = %{
      repository: "example/repo",
      number: 7,
      title: "Search",
      url: "https://example.test/7",
      work: [],
      parts: [],
      step: nil
    }

    {:ok, run} = Work.start(ticket, %{"place" => "headless", "may_push" => "true"})
    run = wait_for(run.id, &(&1.state == "waits"))
    folder = Path.join(root, "home/.koba/runs/#{run.id}")
    settings = folder |> Path.join("settings.json") |> File.read!() |> Jason.decode!()

    assert settings["permissions"]["allow"] == ["Bash(#{folder}/step:*)", "Bash(#{folder}/ask:*)"]
    refute "Bash(git push:*)" in settings["permissions"]["deny"]
    refute "AskUserQuestion" in settings["permissions"]["deny"]
    refute hook(folder, "PreToolUse", "Bash", %{command: "git push"})
    assert read(root, "claude.args") =~ "--session-id\n#{run.id}\n"
  end
end
