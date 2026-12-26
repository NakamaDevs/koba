defmodule Koba.TranscriptFixture do
  @moduledoc """
  Records of a synthetic transcript of Claude Code. All text and all IDs are invented.

  `records/0` has each kind of record, and `counts/0` has the numbers that Koba must find in it.
  Make the text with `text/1`.
  """

  import Koba.CheckpointFixture, only: [line: 1]

  def text(records), do: Enum.map_join(records, "", &line/1)

  @doc "The time of a record, in seconds after the start."
  def time(seconds), do: DateTime.add(~U[2026-06-21 10:00:00Z], seconds)

  def user(content, seconds, fields \\ %{}) do
    Map.merge(
      %{
        "type" => "user",
        "isSidechain" => false,
        "timestamp" => DateTime.to_iso8601(time(seconds)),
        "message" => %{"role" => "user", "content" => content}
      },
      fields
    )
  end

  def human(content, seconds), do: user(content, seconds, %{"origin" => %{"kind" => "human"}})

  def assistant(id, blocks, seconds, fields \\ %{}) do
    Map.merge(
      %{
        "type" => "assistant",
        "isSidechain" => false,
        "timestamp" => DateTime.to_iso8601(time(seconds)),
        "message" => %{"role" => "assistant", "id" => id, "content" => blocks}
      },
      fields
    )
  end

  def say(text), do: %{"type" => "text", "text" => text}
  def think(text), do: %{"type" => "thinking", "thinking" => text, "signature" => "c2lnbg=="}
  def image, do: %{"type" => "image", "source" => %{"type" => "base64", "data" => "aW1hZ2U="}}

  def call(id, name, input \\ %{}),
    do: %{"type" => "tool_use", "id" => id, "name" => name, "input" => input}

  def result(id, content, seconds, fields \\ %{}) do
    block = %{"type" => "tool_result", "tool_use_id" => id, "content" => content}
    user([Map.merge(block, fields)], seconds)
  end

  def title(text), do: %{"type" => "ai-title", "aiTitle" => text}

  @doc "A prompt that a person wrote while the agent worked."
  def queued(prompt, seconds, kind \\ "human") do
    %{
      "type" => "attachment",
      "timestamp" => DateTime.to_iso8601(time(seconds)),
      "attachment" => %{
        "type" => "queued_command",
        "prompt" => prompt,
        "origin" => %{"kind" => kind}
      }
    }
  end

  def records do
    [
      %{"type" => "mode", "mode" => "normal"},
      human("Make the example", 1),
      title("A first title"),
      user("<system-reminder>Be brief</system-reminder>", 2),
      # One response in three lines, with a result between them.
      assistant("msg_1", [think("I look first")], 3),
      assistant("msg_1", [call("call_read", "Read", %{"file_path" => "a.ex"})], 4),
      result("call_read", "the file", 5),
      assistant("msg_1", [call("call_bash", "Bash", %{"command" => "git status"})], 6),
      result("call_bash", [say("clean"), image()], 7, %{"is_error" => true}),
      # An empty thinking block has nothing to read.
      assistant("msg_2", [think("")], 8),
      assistant("msg_2", [say("I make the change")], 9),
      assistant("msg_2", [call("call_edit", "Edit"), call("call_write", "Write")], 10),
      result("call_edit", "done", 11),
      queued("Also add a test", 12),
      queued("<task-notification>x</task-notification>", 13, "task-notification"),
      assistant("msg_3", [call("call_agent", "Agent", %{"prompt" => "Look"})], 14),
      result("call_agent", "found", 15),
      assistant("msg_4", [call("call_skill", "Skill", %{"skill" => "entire:search"})], 16),
      assistant("msg_4", [call("call_entire", "Bash", %{"command" => "entire status"})], 17),
      assistant("msg_4", [call("call_mcp", "mcp__example__get")], 18),
      title("The last title"),
      human([say("Look at this"), image()], 19),
      assistant("msg_5", [say("It is ready")], 20),
      %{"type" => "system", "subtype" => "turn_duration"}
    ]
  end

  def counts do
    %{
      prompts: 3,
      runtime: 2,
      responses: 5,
      steps: 3,
      subagents: 1,
      tools: 7,
      groups: %{edits: 2, bash: 2, read: 1, skills: 1, other: 1},
      entire: 2
    }
  end
end
