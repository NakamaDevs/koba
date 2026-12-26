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
        step: %{number: 3}
      },
      changes
    )
  end

  test "K17-AC1 a headless agent works in a new worktree", %{root: root} do
    {:ok, run} = Work.start(ticket(), %{"place" => "headless", "text" => "Be quick"})
    run = wait_for(run.id, &(&1.state == "waits"))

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

  test "Koba finds the servers" do
    assert [
             %{label: nil, reachable?: true, address: "https://here.example.ts.net"},
             %{label: "mini", reachable?: true},
             %{label: "old", reachable?: false}
           ] = Work.servers()
  end
end
