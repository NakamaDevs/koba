defmodule Koba.StepSessionTest do
  @moduledoc "The small Claude session of one step. See `docs/specs/k23-steps-to-the-end.md`."
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.{Command, Repo, Work}
  alias Koba.Work.{Attempt, Attempts, Handoff, Run, Schema}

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

    test "K23-AC49 the result is the structured output, and the schema describes it" do
      {:ok, prompt} = Work.step_prompt(run!(), 7, [])
      assert prompt =~ "give your result with the tool StructuredOutput"
      refute prompt =~ ~s("result")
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
    refute prompt =~ " FILE"

    assert File.read!(Path.join(started.folder, "step-number")) == "7\n"
    for name <- ~w(ask handoff), do: refute(File.exists?(Path.join(started.folder, name)))
    schema = started.folder |> Path.join("schema.json") |> File.read!() |> Jason.decode!()
    assert schema == Schema.of(7)
    assert args =~ "--output-format\nstream-json\n"
    assert args =~ "--permission-prompts\nnone\n"
    refute File.exists?(Path.join(Path.dirname(started.folder), "events.jsonl"))
    assert File.read!(Path.join(started.folder, "events.jsonl")) =~ "UserPromptSubmit"
    assert File.read!(Path.join(started.folder, "koba")) =~ " #{started.run.id}\n"
  end

  defp events(folder) do
    for line <-
          folder |> Path.join("events.jsonl") |> File.read!() |> String.split("\n", trim: true),
        do: Jason.decode!(line)
  end

  defp stream!(root, step, lines),
    do:
      File.write!(
        Path.join(root, "stream.#{step}"),
        Enum.map(lines, &(Jason.encode!(&1) <> "\n"))
      )

  defp says(parts, more \\ %{}),
    do: Map.merge(%{type: "assistant", message: %{content: List.wrap(parts)}}, more)

  for place <- ~w(rex headless) do
    test "K23-AC49 K23-AC54 the terminal has text, and Koba gets the result, #{place}",
         %{root: root} do
      stream!(root, 7, [
        %{type: "system", subtype: "init"},
        says(%{type: "text", text: "I read \e]0;title\athe spec ✓"}),
        says(%{
          type: "tool_use",
          name: "Bash",
          input: %{command: "echo SECRET", description: "Say"}
        }),
        %{
          type: "user",
          message: %{content: [%{type: "tool_result", is_error: false, content: "CONTENT"}]}
        },
        %{
          type: "user",
          message: %{content: [%{type: "tool_result", is_error: true, content: "Not\nfound"}]}
        },
        says(%{type: "text", text: "INSIDE"}, %{parent_tool_use_id: "a"}),
        %{
          type: "system",
          subtype: "api_retry",
          error: "server_error",
          attempt: 1,
          max_retries: 10
        }
      ])

      started = start!(root, 7, %{place: unquote(place)})
      assert started.status == 0, started.output
      assert started.output =~ "I read ]0;titlethe spec ✓"
      assert started.output =~ "→ Bash echo SECRET"
      assert started.output =~ "✗ Not found"
      assert started.output =~ "Result: done. Good."
      assert started.output =~ "claude --resume #{started.attempt.id}"
      for text <- ["CONTENT", "INSIDE", "{\"", "\e"], do: refute(started.output =~ text)

      events = events(started.folder)
      assert [%{"text" => "I read" <> _}] = Enum.filter(events, &(&1["event"] == "say"))
      assert [%{"text" => text}] = Enum.filter(events, &(&1["event"] == "retry"))
      assert text == "Claude does not answer (server_error). Try 1 of 10."

      assert %{"event" => "result", "handoff" => %{"result" => "done"}, "cost" => 0.25} =
               List.last(events)

      refute File.read!(Path.join(started.folder, "events.jsonl")) =~ ~r/SECRET|CONTENT|INSIDE/
    end
  end

  test "K23-AC50 the hook refuses a wrong output, and Koba does not get it", %{root: root} do
    File.write!(Path.join(root, "handoff.7"), ~s({"result":"changes_needed","summary":"One"}))
    %{folder: folder, status: status} = start!(root, 7)
    assert status == 1
    assert read(root, "handoff.log") =~ "result can be changes_needed only in step 10"
    result = List.last(events(folder))
    assert result["event"] == "result"
    refute Map.has_key?(result, "handoff") or Map.has_key?(result, "error")
    assert start!(root, 10, %{number: "10"}).status == 0
  end

  test "K23-AC51 on Rex the next message goes into the same conversation", %{root: root} do
    run = run!(%{clone: Path.join(root, "workspace/repo"), place: "rex"})
    {:ok, attempt} = Attempts.start(run, [], 7, "claude")
    {:ok, command} = Work.step_command(run, attempt, "start", "Do the step")
    File.write!(Path.join(root, "forget"), "")
    input = Path.join(root, "input")
    File.write!(input, "\nGive your result now\nAnother line\n")
    assert {output, 0} = Command.run(command, env: Work.environment(), input: input)
    assert output =~ "Koba writes the next message here."
    assert read(root, "claude.args") =~ "--resume\n#{attempt.id}\n"
    assert read(root, "claude.prompt") == "Give your result now\n"
    folder = Path.join(root, "home/.koba/runs/#{run.id}/#{attempt.id}")
    results = Enum.filter(events(folder), &(&1["event"] == "result"))
    assert Enum.map(results, &Map.has_key?(&1, "handoff")) == [false, true]

    # Koba ends the attempt after two turns without a result, so its program ends too.
    File.write!(Path.join(root, "mute"), "")
    File.write!(input, "One\nTwo\nThree\n")
    File.write!(Path.join(root, "turns"), "")
    assert {_, 1} = Command.run(command, env: Work.environment(), input: input)
    assert read(root, "turns") == "x\nx\n"
  end

  test "K23-AC40 the number of the reset wins, and a broken program has an error", %{root: root} do
    limit = %{status: "rejected", resetsAt: 1_900_000_000}

    stream!(root, 7, [
      %{type: "rate_limit_event", rate_limit_info: limit},
      says([], %{error: "rate_limit"}),
      %{type: "result", is_error: true, result: "Limit · resets 3pm"}
    ])

    File.write!(Path.join(root, "break"), "")
    %{folder: folder, status: 1} = start!(root, 7)

    assert %{"error" => "rate_limit", "resets" => 1_900_000_000, "text" => "Limit" <> _} =
             List.last(events(folder))

    File.rm!(Path.join(root, "stream.7"))
    %{folder: folder, status: 1} = start!(root, 7, %{number: "8"})
    assert %{"error" => "ended", "text" => text} = List.last(events(folder))
    assert text =~ "ended with the status 1 and without a result. It broke"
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
        assert permissions["allow"] == []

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
