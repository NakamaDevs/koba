defmodule Koba.WorkTest do
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.Work
  alias Koba.Work.{Events, Run, Steps}

  setup do
    %{root: agents!()}
  end

  defp ticket(changes \\ %{}) do
    Map.merge(
      %{
        repository: "example/repo",
        number: 7,
        title: "Search: all links, now!",
        url: "https://example.test/7",
        work: [],
        parts: [],
        step: %{number: 3}
      },
      changes
    )
  end

  test "K23-AC26 an agent with one conversation gets words for an action of Koba", %{root: root} do
    instructions!(root, %{
      ".koba/steps/09.md" => "Program: mise run verify",
      ".koba/steps/12.md" => "Program: koba:push-main",
      ".koba/steps/16.md" => "Program: koba:release\nChange the version."
    })

    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    wait_for(run.id, &(&1.cost > 0))
    prompt = read(root, "claude.prompt")
    assert prompt =~ "Run `mise run verify`."
    assert prompt =~ "Push to the main branch after the yes of the owner."
    assert prompt =~ "after the yes of the owner.\n     Change the version."
    refute prompt =~ "koba:"
  end

  test "K17-AC1 a headless agent works in a new worktree", %{root: root} do
    {:ok, run} = Work.start(ticket(), %{"place" => "headless", "text" => "Be quick"})
    # The cost comes at the end of the program, after the last message.
    run = wait_for(run.id, &(&1.state == "waits" and &1.cost > 0))

    assert run.folder == ".worktrees/GH-7-search-all-links-now"
    assert run.branch == "feat/GH-7-search-all-links-now"
    assert read(root, "claude.folder") =~ "/workspace/repo/#{run.folder}\n"
    assert {run.step, run.step_text, run.message} == {7, "Write the tests", "Which color?"}
    assert run.cost == 0.25
    # The worktree is not a change of the clone.
    assert Koba.GitFixture.git!(Path.join(root, "workspace/repo"), ~w(status --porcelain)) == ""

    prompt = read(root, "claude.prompt")
    assert prompt =~ "#7 of example/repo: https://example.test/7"
    assert prompt =~ "Start at step 3 of 20"
    assert prompt =~ "Be quick"
    assert prompt =~ "/.koba/runs/#{run.id}/step 7"
    assert read(root, "claude.args") =~ "--session-id\n#{run.id}\n"
  end

  test "the command of a tool does not go to Koba", %{root: _root} do
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    run = wait_for(run.id, &(&1.state == "waits"))
    assert Enum.any?(run.events, &(&1["tool"] == "Bash" and &1["text"] == "Run it"))
    refute inspect(run.events) =~ "secret"
  end

  test "K22-AC3 a new worktree has the folder, the name, and the base of koba.json", %{root: root} do
    source = Path.join(root, "source")
    Koba.GitFixture.git!(source, ~w(checkout -q -b dev))
    Koba.GitFixture.commit!(source, "only on dev")

    {:ok, config} =
      Koba.Config.normalize(%{
        "schema_version" => 1,
        "repositories" => [
          %{
            "repository" => "example/repo",
            "path" => "repo",
            "default_branch" => "dev",
            "branch_names" => "work/{ticket}_{title}",
            "worktrees" => "copies/agents"
          }
        ]
      })

    file = Path.join(root, "koba.json")
    File.write!(file, Koba.Config.encode(config))
    :ok = Koba.Workspace.read_config(file)

    {:ok, run} = Work.start(ticket(), %{"place" => "headless", "kind" => "fix"})
    run = wait_for(run.id, &(&1.state == "waits"))

    assert run.folder == "copies/agents/GH-7-search-all-links-now"
    assert run.branch == "work/GH-7_search-all-links-now"
    clone = Path.join(root, "workspace/repo")
    folder = Path.join(clone, run.folder)
    assert Koba.GitFixture.git!(folder, ~w(log -1 --format=%s)) == "only on dev"
    assert Koba.GitFixture.git!(folder, ~w(branch --show-current)) == run.branch
    assert Koba.GitFixture.git!(clone, ~w(status --porcelain)) == ""

    # Another file beside the worktree is still a change.
    File.write!(Path.join(clone, "copies/agents/note.txt"), "x")
    assert Koba.GitFixture.git!(clone, ~w(status --porcelain)) =~ "copies/"
  end

  test "K17-AC1 the worktree that exists stays", %{root: root} do
    Koba.GitFixture.git!(
      Path.join(root, "workspace/repo"),
      ~w(worktree add -q -b fix/7-old .worktrees/old)
    )

    work = [%{"folder" => ".worktrees/old", "branch" => "fix/7-old"}]
    {:ok, run} = Work.start(ticket(%{work: work}), %{"place" => "headless"})
    run = wait_for(run.id, &(&1.state == "waits"))
    assert {run.folder, run.branch} == {".worktrees/old", "fix/7-old"}
    assert read(root, "claude.folder") =~ "/.worktrees/old\n"
  end

  test "K17-AC2 K17-AC8 an agent on a Rex server", %{root: root} do
    :ok = Work.save_setting(place: "rex", server: nil, folders: %{"mini" => root <> "/workspace"})
    {:ok, run} = Work.start(ticket(), %{"server" => "mini"})
    run = wait_for(run.id, & &1.session)

    assert {run.place, run.server, run.block} == {"rex", "mini", "block:1"}

    assert read(root, "rex.log") =~
             "-S mini new GH-7-search-all-links-now --interactive --json --"

    assert read(root, "claude.prompt") =~ "Start at step 3"

    assert :ok = Work.say(run, nil, "Blue")
    assert read(root, "rex.log") =~ "-S mini send -s session:1 -b block:1 -- Blue\n"
    assert read(root, "rex.log") =~ "send-key -s session:1 -b block:1 enter"

    File.write!(Path.join(root, "closed"), "")
    assert look_for(run.id, & &1.finished_at).state == "ended"
  end

  test "K17-AC8 a question before the start, and a new start with the same instructions", %{
    root: root
  } do
    File.write!(Path.join(root, "silent"), "")
    {:ok, run} = Work.start(ticket(), %{"place" => "rex", "text" => "Be quick"})
    wait_for(run.id, & &1.session)
    assert look_for(run.id, &(&1.state == "asks")).message =~ "before the agent starts"

    File.write!(Path.join(root, "closed"), "")
    run = look_for(run.id, & &1.finished_at)
    assert run.state == "ended"
    assert read(root, "rex.log") =~ "kill session:1"

    File.rm!(Path.join(root, "silent"))
    assert :ok = Work.say(run, nil, "")
    wait_for(run.id, & &1.session)
    assert read(root, "claude.prompt") =~ "Be quick"
    assert read(root, "claude.args") =~ "--session-id"
  end

  test "K17-AC5 the Rex app of this computer shows the session", %{root: root} do
    app = fn id, transport ->
      %{
        client_id: id,
        connection_state: "connected",
        connected_at: "2026-12-26T0#{String.length(id)}:00:00Z",
        info: %{kind: "app", label: id},
        principal: %{transport: transport}
      }
    end

    clients = fn list ->
      File.write!(Path.join(root, "clients.json"), Jason.encode!(%{clients: list}))
    end

    {:ok, run} = Work.start(ticket(), %{"place" => "rex"})
    run = wait_for(run.id, & &1.session)

    clients.([app.("far", "tailscale"), app.("here", "unix")])
    assert :ok = Work.Rex.show(run)
    assert read(root, "rex.log") =~ "-C here do session.select session_id=session:1"

    assert read(root, "open.log") == "-b com.superlogical.rex\n"

    # An app on another computer cannot come to the front here.
    clients.([app.("far", "tailscale")])
    assert :ok = Work.Rex.show(run)
    assert read(root, "open.log") == "-b com.superlogical.rex\n"

    clients.([])
    assert {:error, "Open the Rex app first" <> _} = Work.Rex.show(run)
  end

  test "K17-AC2 another server needs a folder" do
    assert {:error, "Set the folder" <> _} =
             Work.start(ticket(), %{"place" => "rex", "server" => "mini"})
  end

  test "K17-AC3 a ticket has one active agent, and the page of the lists knows it", %{root: root} do
    File.write!(Path.join(root, "hold"), "")
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    assert {:error, "An agent already works" <> _} = Work.start(ticket(), %{})
    assert Work.of(Work.active(), ticket()).id == run.id

    wait_for(run.id, &(&1.state == "working"))
    assert {:error, "The agent works now" <> _} = Work.say(run, nil, "Blue")

    assert :ok = Work.stop(run)
    assert %{state: "stopped", finished_at: %DateTime{}} = Work.get(run.id)
    assert Work.of(Work.active(), ticket()) == nil
  end

  test "the page of a ticket has the active agent first, and not a newer one that failed" do
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    run = wait_for(run.id, &(&1.state == "waits"))
    later = DateTime.add(run.started_at, 60)

    Repo.insert!(%{
      run
      | id: Ecto.UUID.generate(),
        state: "failed",
        started_at: later,
        finished_at: later,
        __meta__: %Run{}.__meta__
    })

    assert [%{state: "waits"}, %{state: "failed"}] = Work.runs("example/repo", 7)
    assert run.prompt =~ "Work only on this ticket"
  end

  test "K17-AC4 a message continues the conversation at a step", %{root: root} do
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    run = wait_for(run.id, &(&1.state == "waits"))

    assert {:error, _} = Work.say(run, "", " ")
    assert :ok = Work.say(run, "9", "Blue")
    run = wait_for(run.id, &(&1.cost == 0.5))

    assert read(root, "claude.args") =~ "--resume\n#{run.id}\n"
    prompt = read(root, "claude.prompt")
    assert prompt =~ "Go to step 9, Local checks. #{Steps.default(9)}"
    assert prompt =~ "Blue"
  end

  test "K17-AC4 a stopped agent continues" do
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    run = wait_for(run.id, &(&1.state == "waits"))
    :ok = Work.stop(run)
    assert :ok = Work.say(run, nil, "Go on")
    assert wait_for(run.id, &(&1.cost == 0.5)).finished_at == nil
  end

  test "K17-AC6 the owner changes a step for one repository", %{root: root} do
    :ok = Steps.save("", 5, "Plan in three lines", false)
    :ok = Steps.save("Example/Repo", 7, "Test first, always", false)
    :ok = Steps.save("example/repo", 18, "No store", true)

    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    wait_for(run.id, &(&1.state == "waits"))
    prompt = read(root, "claude.prompt")

    assert prompt =~ "5. Plan: Plan in three lines"
    assert prompt =~ "7. Tests and code: Test first, always"
    assert prompt =~ "18. Store approval: skip this step."

    assert Steps.get("example/other", 7).instructions == Steps.default(7)
    assert Steps.get("example/other", 5).from == :all
    :ok = Steps.reset("example/repo", 7)
    assert Steps.get("example/repo", 7).from == :koba
  end

  defp prompt(root, ticket) do
    {:ok, run} = Work.start(ticket, %{"place" => "headless"})
    run = wait_for(run.id, &(&1.state == "waits"))
    {run, read(root, "claude.prompt")}
  end

  # Each text comes after the one before it.
  defp in_order?(prompt, texts) do
    Enum.reduce_while(texts, prompt, fn text, rest ->
      case String.split(rest, text, parts: 2) do
        [_, rest] -> {:cont, rest}
        _ -> {:halt, nil}
      end
    end) != nil
  end

  test "K19-AC1 without files the prompt has the texts of Koba and nothing about files", %{
    root: root
  } do
    {_run, prompt} = prompt(root, ticket(%{parts: ["apps/web"]}))

    for step <- Steps.list(),
        do: assert(prompt =~ "\n#{step.number}. #{step.name}: #{step.instructions}\n")

    refute prompt =~ ".koba/steps"
    refute prompt =~ "later text wins"
  end

  test "K19-AC2 K19-AC3 K19-AC6 the parent and the child of the ticket", %{root: root} do
    instructions!(root, %{
      ".koba/steps/07.md" => "Test first\n\n- Use synthetic data",
      "apps/web/.koba/steps/07.md" => "Test the page",
      "apps/api/.koba/steps/07.md" => "Test the protocol"
    })

    {run, prompt} = prompt(root, ticket(%{parts: ["apps/web"]}))
    assert run.parts == ["apps/web"]

    texts = [
      "7. Tests and code:",
      "text of Koba",
      Steps.default(7),
      ".koba/steps/07.md",
      "Test first",
      "Use synthetic data",
      "apps/web/.koba/steps/07.md",
      "Test the page",
      "8. Committed on a branch: #{Steps.default(8)}"
    ]

    assert in_order?(prompt, texts)
    assert prompt =~ "the later text wins"
    refute prompt =~ "Test the protocol"
    refute prompt =~ "apps/api"

    assert :ok = Work.say(run, "7", "Blue")
    wait_for(run.id, &(&1.cost == 0.5))
    message = read(root, "claude.prompt")

    assert in_order?(message, [
             "Go to step 7, Tests and code",
             Steps.default(7),
             "Test first",
             "Test the page",
             "the later text wins",
             "Blue"
           ])

    refute message =~ "Test the protocol"
  end

  test "K19-AC4 a ticket without parts gets the list of the parts", %{root: root} do
    instructions!(root, %{
      ".koba/steps/07.md" => "Test first",
      "apps/web/.koba/steps/07.md" => "Test the page",
      "apps/api/.koba/steps/09.md" => "Run the checks of the protocol"
    })

    {run, prompt} = prompt(root, ticket())
    assert run.parts == []
    assert prompt =~ "Test first"
    assert prompt =~ "`apps/api`, `apps/web`"
    assert prompt =~ "Before you change a part, read"
    refute prompt =~ "Test the page"

    assert :ok = Work.say(run, "7", nil)
    wait_for(run.id, &(&1.cost == 0.5))
    message = read(root, "claude.prompt")
    assert message =~ "Test first"
    assert message =~ "`apps/web/.koba/steps/07.md`"
    refute message =~ "apps/api"
  end

  test "K19-AC5 a part that does not exist is not in the prompt", %{root: root} do
    instructions!(root, %{"apps/web/.koba/steps/07.md" => "Test the page"})
    {run, prompt} = prompt(root, ticket(%{parts: ["../other", "no/such"]}))
    assert run.parts == []
    refute prompt =~ "../other"
    refute prompt =~ "no/such"
    assert prompt =~ "`apps/web`"
  end

  test "K19-AC7 a text of the database comes before the file, and stays", %{root: root} do
    :ok = Steps.save("example/repo", 7, "Test in the evening\nand at noon", false)
    instructions!(root, %{".koba/steps/07.md" => "Test first"})
    {_run, prompt} = prompt(root, ticket())

    assert in_order?(prompt, [
             "Test in the evening\n     and at noon",
             ".koba/steps/07.md",
             "Test first"
           ])

    assert %{instructions: "Test in the evening" <> _, from: :repository} =
             Steps.get("example/repo", 7)
  end

  test "K19-AC8 a file skips a step, and a later file makes it active for its part", %{root: root} do
    :ok = Steps.save("example/repo", 5, "No plan", true)

    instructions!(root, %{
      ".koba/steps/05.md" => "Plan in three lines",
      ".koba/steps/17.md" => "Skip this step.",
      ".koba/steps/18.md" => "Skip this step.\n",
      "apps/web/.koba/steps/18.md" => "Ask the store",
      "apps/web/.koba/steps/09.md" => "Skip this step."
    })

    {run, prompt} = prompt(root, ticket())
    assert prompt =~ "17. Deploy: skip this step.\n"
    assert prompt =~ "18. Store approval: skip this step.\n"
    assert prompt =~ "Plan in three lines"
    refute prompt =~ "5. Plan: skip"
    assert prompt =~ "9. Local checks: #{Steps.default(9)}"

    # The order of the owner wins.
    assert :ok = Work.say(run, "18", nil)
    wait_for(run.id, &(&1.cost == 0.5))
    message = read(root, "claude.prompt")
    assert message =~ Steps.default(18)
    refute message =~ "Skip this step"

    {_run, prompt} = prompt(root, ticket(%{number: 8, parts: ["apps/web"]}))
    assert prompt =~ "17. Deploy: skip this step.\n"
    refute prompt =~ "18. Store approval: skip"

    assert in_order?(prompt, [
             "18. Store approval:",
             ".koba/steps/18.md",
             "Skip this step.",
             "Ask the store"
           ])

    refute prompt =~ "9. Local checks: skip"
    assert in_order?(prompt, [Steps.default(9), "apps/web/.koba/steps/09.md", "Skip this step."])
  end

  test "K19-AC9 a long file starts no agent and sends no message", %{root: root} do
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    run = wait_for(run.id, &(&1.state == "waits"))

    instructions!(root, %{".koba/steps/07.md" => String.duplicate("a", 4_001)})
    assert {:error, message} = Work.start(ticket(%{number: 8}), %{"place" => "headless"})
    assert message =~ ".koba/steps/07.md"
    assert message =~ "4,000 bytes"
    assert Work.runs("example/repo", 8) == []

    assert {:error, ^message} = Work.say(run, "7", "Blue")
    # A message without a step needs no file.
    assert :ok = Work.say(run, nil, "Blue")
    wait_for(run.id, &(&1.cost == 0.5))
  end

  test "K19 without a default branch the agent reads the files itself", %{root: root} do
    clone = Path.join(root, "workspace/repo")
    # The worktree exists, because Koba cannot make one without the default branch.
    Koba.GitFixture.git!(clone, ~w(worktree add -q -b fix/7-old .worktrees/old))
    Koba.GitFixture.git!(clone, ~w(update-ref -d refs/remotes/origin/main))
    work = [%{"folder" => ".worktrees/old", "branch" => "fix/7-old"}]

    {run, prompt} = prompt(root, ticket(%{work: work}))
    assert prompt =~ "Koba could not read the files"
    assert prompt =~ "`.koba/steps/07.md`"

    assert :ok = Work.say(run, "7", nil)
    wait_for(run.id, &(&1.cost == 0.5))
    assert read(root, "claude.prompt") =~ "Koba could not read the files"
  end

  test "K17-AC8 an error of the program ends the run", %{root: root} do
    File.write!(Path.join(root, "break"), "")
    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    run = wait_for(run.id, & &1.finished_at)
    assert run.state == "failed"
    assert run.message =~ "It broke"
  end

  test "K17-AC8 a worktree that Git refuses is an error with its text" do
    {:ok, run} =
      Work.start(ticket(%{work: [%{"folder" => nil, "branch" => "main"}]}), %{
        "place" => "headless"
      })

    run = wait_for(run.id, & &1.finished_at)
    assert run.state == "failed"
    assert run.message =~ "main"
  end

  test "the push rule follows the form", %{root: root} do
    settings = fn run ->
      root |> read("home/.koba/runs/#{run.id}/settings.json") |> Jason.decode!()
    end

    {:ok, run} = Work.start(ticket(), %{"place" => "headless"})
    wait_for(run.id, &(&1.state == "waits"))
    assert "Bash(git push:*)" in settings.(run)["permissions"]["deny"]

    {:ok, run} = Work.start(ticket(%{number: 8}), %{"place" => "headless", "may_push" => "true"})
    wait_for(run.id, &(&1.state == "waits"))
    refute "Bash(git push:*)" in settings.(run)["permissions"]["deny"]
    assert "Bash(gh pr merge:*)" in settings.(run)["permissions"]["deny"]
  end

  test "K23-AC27 a command that only reads a release has no rule", %{root: root} do
    for {place, number, kind} <- [{"headless", 7, "deny"}, {"rex", 8, "ask"}] do
      {:ok, run} = Work.start(ticket(%{number: number}), %{"place" => place})
      look_for(run.id, &(&1.state == "waits"))
      settings = root |> read("home/.koba/runs/#{run.id}/settings.json") |> Jason.decode!()
      rules = settings["permissions"][kind]

      for action <- ~w(create new edit delete delete-asset upload),
          do: assert("Bash(gh release #{action}:*)" in rules)

      # The action after an option is not visible to a rule.
      assert "Bash(gh release -*)" in rules
      refute "Bash(gh release:*)" in rules
      refute Enum.any?(rules, &(&1 =~ ~r/release (list|view)/))
    end
  end

  test "a second server of Koba gives its sessions another name", %{root: root} do
    Application.put_env(:koba, :session_prefix, "test-")
    on_exit(fn -> Application.delete_env(:koba, :session_prefix) end)
    {:ok, run} = Work.start(ticket(), %{"place" => "rex"})
    look_for(run.id, &(&1.session != nil))
    assert read(root, "rex.log") =~ "new test-GH-7-"
  end

  test "only a decision of the owner waits for an answer in the terminal", %{root: root} do
    program = Path.join(root, "event.pl")
    File.cp!(Application.app_dir(:koba, "priv/work/event.pl"), program)

    ask = fn tool, command ->
      input = Path.join(root, "input.json")

      File.write!(
        input,
        Jason.encode!(%{
          hook_event_name: "PermissionRequest",
          tool_name: tool,
          tool_input: %{command: command, description: "Do it"}
        })
      )

      {answer, 0} = Koba.Command.run(["perl", program], input: input)
      answer
    end

    for {tool, command} <- [
          {"Bash", "cd app && git -C . push origin main"},
          {"Bash", "gh release create v1"},
          {"Bash", "gh pr merge 1"},
          {"AskUserQuestion", nil}
        ],
        do: assert(ask.(tool, command) == "")

    answer = Jason.decode!(ask.("Bash", "for X in A; do rm ${${(P)X}[1]}; done"))
    assert answer["hookSpecificOutput"]["decision"]["behavior"] == "deny"

    # A refused command does not say that the agent waits.
    lines = root |> read("events.jsonl") |> String.split("\n", trim: true)
    assert %{"event" => "refused", "text" => "Do it"} = Jason.decode!(List.last(lines))
    refute read(root, "events.jsonl") =~ "rm $"
  end

  test "a question of a terminal waits for the owner" do
    line = fn map -> Jason.encode!(map) <> "\n" end
    run = %Run{state: "working", place: "rex"}
    ask = line.(%{"event" => "PermissionRequest", "tool" => "Bash", "text" => "Push the branch"})

    assert %{state: "asks", message: message} = Events.changes(ask, run)
    assert message =~ "permission to use Bash: Push the branch"

    done = ask <> line.(%{"event" => "PostToolUse", "tool" => "Bash", "text" => ""})
    assert Events.changes(done, run).state == "working"
    # Headless, a rule already gave the answer.
    assert Events.changes(ask, %{run | place: "headless"}).state == "working"
    assert Events.changes(ask, %{run | seen: 1}) == nil
  end

  test "K21-AC3 the message goes away when the agent works again" do
    line = fn map -> Jason.encode!(map) <> "\n" end
    run = %Run{state: "working", place: "rex"}
    stop = line.(%{"event" => "Stop", "text" => "Which color?"})
    assert %{state: "waits", message: "Which color?"} = Events.changes(stop, run)

    answer = stop <> line.(%{"event" => "UserPromptSubmit", "text" => "Blue"})
    assert %{state: "working", message: nil} = Events.changes(answer, run)

    # Koba read the first line before.
    waits = %{run | state: "waits", message: "Which color?", seen: 1}
    assert %{state: "working", message: nil} = Events.changes(answer, waits)

    ask = line.(%{"event" => "PermissionRequest", "tool" => "Bash", "text" => "Push"})
    done = ask <> line.(%{"event" => "PostToolUse", "tool" => "Bash", "text" => ""})
    assert %{state: "working", message: nil} = Events.changes(done, run)
  end

  test "K21-AC3 an answer on Rex closes the message at once", %{root: root} do
    {:ok, run} = Work.start(ticket(), %{"place" => "rex"})
    wait_for(run.id, & &1.session)
    run = look_for(run.id, &(&1.state == "waits"))
    assert run.message == "Which color?"

    assert :ok = Work.say(run, nil, "Blue")
    assert %{state: "working", message: nil} = Work.get(run.id)
    assert read(root, "rex.log") =~ "-- Blue\n"
  end

  test "Koba finds the servers" do
    assert [
             %{label: nil, reachable?: true, address: "https://here.example.ts.net"},
             %{label: "mini", reachable?: true},
             %{label: "old", reachable?: false}
           ] = Work.servers()
  end
end
