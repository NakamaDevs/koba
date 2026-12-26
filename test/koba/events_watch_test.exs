defmodule Koba.EventsWatchTest do
  @moduledoc "What the lines of a session say about its end. See `docs/specs/k23-steps-to-the-end.md`."
  use ExUnit.Case, async: true

  alias Koba.Work.{Events, Outcome}

  defp event(name, more \\ %{}),
    do: Map.merge(%{"event" => name, "at" => 1000, "text" => ""}, more)

  defp tool(name, id, more \\ %{}),
    do: event(name, Map.merge(%{"tool" => "Bash", "id" => id}, more))

  test "K23-AC38 which tool still works" do
    a = tool("PreToolUse", "a")
    b = tool("PreToolUse", "b")
    assert Events.busy?([a])
    assert Events.busy?([a, b, tool("PostToolUse", "a")])

    for name <- ~w(PostToolUse PostToolUseFailure PermissionDenied refused),
        do: refute(Events.busy?([a, tool(name, "a")]))

    # A rule refused the first one, and wrote no line for it.
    refute Events.busy?([
             a,
             b,
             tool("PostToolUse", "b"),
             tool("PreToolUse", "c"),
             tool("PostToolUse", "c")
           ])

    # A subagent has its own tools, and the call that waits for it is not a tool that hangs.
    agent = %{"agent" => "x"}
    call = tool("PreToolUse", "t", %{"tool" => "Agent"})
    refute Events.busy?([call, tool("PreToolUse", "d", agent), tool("PostToolUse", "d", agent)])
    assert Events.busy?([call, tool("PreToolUse", "d", agent), a, tool("PostToolUse", "a")])
    refute Events.busy?([a, event("Stop")])
    assert Events.busy?([a, event("Stop", %{"background" => true})])
  end

  defp read(events, place \\ "rex") do
    text = Enum.map_join(events, &(Jason.encode!(&1) <> "\n"))
    attempt = %Koba.Work.Attempt{kind: "claude", step: 2, state: "working"}
    {changes, now} = Outcome.read(text, attempt, place)
    Map.put(changes, :now, now)
  end

  defp failure(error, more \\ %{}),
    do: event("StopFailure", Map.merge(%{"error" => error, "text" => "Error."}, more))

  test "K23-AC40 a limit and an overload are not a failure of the step" do
    assert %{state: "waits", resume_at: at} = read([failure("rate_limit", %{"resets" => 5000})])
    assert DateTime.to_unix(at) == 5060
    assert %{state: "waits", resume_at: at} = read([failure("rate_limit")])
    assert DateTime.to_unix(at) == 1000 + 30 * 60

    for error <- ~w(server_error unknown) do
      assert %{state: "waits", resume_at: at} = read([failure(error)])
      assert DateTime.to_unix(at) == 1000 + 5 * 60
    end

    # Claude Code can go on by itself.
    assert %{state: "working", resume_at: nil} =
             read([failure("rate_limit"), event("UserPromptSubmit")])

    # This is not without an end, and work between the errors starts the count again.
    turns =
      List.duplicate([failure("server_error"), event("UserPromptSubmit")], 11) |> List.flatten()

    assert %{state: "failed"} = read(turns ++ [failure("server_error")])
    assert %{state: "waits"} = read(turns ++ [tool("PostToolUse", "a"), failure("server_error")])
  end

  test "K23-AC41 only the owner can correct an account" do
    assert %{state: "stopped", message: text} = read([failure("authentication_failed")])
    assert text =~ "`claude auth login`"
    assert %{state: "stopped"} = read([failure("billing_error")])
    assert %{state: "failed"} = read([failure("invalid_request")])
    # An error of a subagent is not the end of the turn.
    assert %{state: "working"} =
             read([event("UserPromptSubmit"), failure("rate_limit", %{"agent" => "x"})])
  end

  test "K23-AC42 a command in the background is not a missing handoff" do
    stop = event("Stop", %{"background" => true})
    assert %{state: "working", now: nil} = read([stop])
    assert %{now: :remind} = read([stop, event("UserPromptSubmit"), event("Stop")])
    # The headless program ended, so nothing starts the next turn.
    assert %{now: :remind} = read([stop], "headless")
    handoff = event("handoff", %{"handoff" => %{"result" => "done", "summary" => "Good."}})
    assert %{state: "done"} = read([handoff, stop])
  end

  test "K23-AC43 since when a program waits" do
    program = fn status, at ->
      event("program", %{"at" => at, "result" => %{"status" => status}})
    end

    assert Events.waits_since([program.(1, 1), program.(10, 2), event("again"), program.(10, 3)]) ==
             2

    assert Events.waits_since([program.(10, 2), program.(0, 3)]) == nil
    assert Events.waits_since([]) == nil
  end

  @tag :tmp_dir
  test "K23-AC40 the time in the text of Claude Code", %{tmp_dir: folder} do
    File.cp!("priv/work/event.pl", Path.join(folder, "event.pl"))
    now = System.os_time(:second)

    resets = fn text ->
      hook = %{hook_event_name: "StopFailure", error: "rate_limit", last_assistant_message: text}
      File.write!(Path.join(folder, "hook"), Jason.encode!(hook))
      System.shell("TZ=UTC perl '#{folder}/event.pl' < '#{folder}/hook'")

      line =
        folder |> Path.join("events.jsonl") |> File.read!() |> String.split("\n") |> Enum.at(-2)

      line = Jason.decode!(line)
      line["resets"] && DateTime.from_unix!(line["resets"])
    end

    assert %{hour: 15, minute: 45, second: 0} =
             at = resets.("You've hit your session limit · resets 3:45pm")

    assert DateTime.to_unix(at) in (now - 60)..(now + 86_400)
    assert %{hour: 0} = at = resets.("You've hit your weekly limit · resets Mon 12:00am")
    assert Date.day_of_week(at) == 1
    # Tokyo is 9 hours before UTC, and has no other time in the summer.
    assert %{hour: 6} = resets.("Limit · resets 3pm (Asia/Tokyo)")
    day = Date.add(Date.utc_today(), 5)
    at = resets.("Limit · resets #{Calendar.strftime(day, "%b %-d")}, 3pm (UTC)")
    assert DateTime.to_date(at) == day
    assert resets.("API Error: Request rejected (429)") == nil
  end
end
