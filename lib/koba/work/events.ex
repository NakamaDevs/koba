defmodule Koba.Work.Events do
  @moduledoc "Reads the lines that the hooks of an agent write, and says what the agent does."

  alias Koba.Work.Question

  # The page shows only the last ones.
  @kept 60

  @doc """
  Gives the changes of the run, or nil when there is no new line.

  `:questions` is not a field of the run. It has what occurs to the questions, in order:
  `{:ask, line, step, parts}` and `{:close, line, text}`.
  """
  def changes(text, run) do
    events =
      for line <- String.split(text, "\n", trim: true),
          {:ok, %{"event" => _} = event} <- [Jason.decode(line)],
          do: event

    if length(events) > run.seen do
      new = Enum.drop(events, run.seen)

      Map.merge(
        Enum.reduce(new, %{state: run.state}, &apply_event(&1, &2, run.place)),
        %{
          seen: length(events),
          events: events |> shown() |> Enum.take(-@kept),
          questions: questions(new, run)
        }
      )
    end
  end

  # Only a message of the owner closes a question. The call of `ask` itself also gives events.
  defp questions(events, run) do
    {found, _step} =
      events
      |> Enum.with_index(run.seen + 1)
      |> Enum.flat_map_reduce(run.step, fn
        {%{"event" => "step"} = event, _line}, _step ->
          {[], event["step"]}

        {%{"event" => "ask"} = event, line}, step ->
          case Question.check(event) do
            {:ok, parts} -> {[{:ask, line, step, parts}], step}
            {:error, _} -> {[], step}
          end

        {%{"event" => "UserPromptSubmit"} = event, line}, step ->
          {[{:close, line, event["text"]}], step}

        _, step ->
          {[], step}
      end)

    found
  end

  # What is only noise for a person.
  defp shown(events) do
    for event <- events,
        event["event"] not in ~w(PostToolUse SessionStart SessionEnd review),
        do: Map.drop(event, ~w(questions handoff result review))
  end

  @doc "The last event with this name, or nil."
  def last(text, name) do
    text
    |> String.split("\n", trim: true)
    |> Enum.reverse()
    |> Enum.find_value(fn line ->
      case Jason.decode(line) do
        {:ok, %{"event" => ^name} = event} -> event
        _ -> nil
      end
    end)
  end

  defp apply_event(%{"event" => "step"} = event, changes, _place),
    do: Map.merge(changes, %{step: event["step"], step_text: event["text"]})

  defp apply_event(%{"event" => "failed"} = event, changes, _place),
    do: Map.merge(changes, %{state: "failed", message: event["text"]})

  defp apply_event(%{"event" => "Stop"} = event, changes, _place),
    do: Map.merge(changes, %{state: "waits", message: event["text"]})

  # Only a terminal can show a question. Headless, a rule already answered.
  defp apply_event(%{"event" => event, "tool" => tool} = data, changes, "rex")
       when event == "PermissionRequest" or
              (event == "PreToolUse" and tool in ~w(AskUserQuestion ExitPlanMode)),
       do: Map.merge(changes, %{state: "asks", message: question(tool, data["text"])})

  # The end of a turn of a headless agent also ends its program.
  defp apply_event(%{"event" => "SessionEnd"}, changes, "rex"),
    do: Map.put(changes, :state, "ended")

  defp apply_event(%{"event" => event}, changes, _place)
       when event in ~w(SessionStart UserPromptSubmit PreToolUse PostToolUse),
       do: Map.merge(changes, %{state: "working", message: nil})

  defp apply_event(_event, changes, _place), do: changes

  defp question("AskUserQuestion", text), do: text
  defp question("ExitPlanMode", _text), do: "The agent asks if its plan is right."
  defp question(tool, ""), do: "The agent asks for permission to use #{tool}."
  defp question(tool, text), do: "The agent asks for permission to use #{tool}: #{text}"
end
