defmodule Koba.Work.Events do
  @moduledoc "Reads the lines that the hooks of an agent write, and says what the agent does."

  alias Koba.Work.Question

  # The page shows only the last ones.
  @kept 60
  # What is only noise for a person.
  @hidden ~w(PostToolUse PostToolUseFailure PermissionDenied SessionStart SessionEnd review again)
  # In a step, the lines of `claude.pl` already say this.
  @step ~w(Stop StopFailure)

  @doc """
  Gives the changes of the run, or nil when there is no new line. The place `step` is for the session
  of one step, on Rex and headless: only its line `result` ends a turn.

  `:questions` is not a field of the run. It has what occurs to the questions, in order:
  `{:ask, line, step, parts}` and `{:close, line, text}`.
  """
  def changes(text, run) do
    events = all(text)

    if length(events) > run.seen do
      new = Enum.drop(events, run.seen)

      Map.merge(
        Enum.reduce(new, %{state: run.state}, &apply_event(&1, &2, run.place)),
        %{
          seen: length(events),
          events: events |> shown(run.place) |> Enum.take(-@kept),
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

  defp shown(events, place) do
    hidden = if place == "step", do: @hidden ++ @step, else: @hidden

    for event <- events,
        event["event"] not in hidden,
        event["event"] == "refused" or event["tool"] != "StructuredOutput",
        do: Map.drop(event, ~w(questions handoff result review id agent))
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

  @doc "The events of the text, in their order."
  def all(text) do
    for line <- String.split(text, "\n", trim: true),
        {:ok, %{"event" => _} = event} <- [Jason.decode(line)],
        do: event
  end

  @doc """
  If a tool or a command in the background works after the last line. A tool can be refused without
  another line, so the next tool of the same agent ends it. A subagent writes its own lines.
  """
  def busy?(events) do
    open =
      Enum.reduce(events, %{}, fn event, open ->
        agent = event["agent"]
        {ids, ended?} = Map.get(open, agent, {[], false})

        case event["event"] do
          "PreToolUse" ->
            ids = if ended?, do: [], else: ids
            ids = if event["tool"] in ~w(Agent Task), do: ids, else: [event["id"] | ids]
            Map.put(open, agent, {ids, false})

          name when name in ~w(PostToolUse PostToolUseFailure PermissionDenied refused) ->
            Map.put(open, agent, {List.delete(ids, event["id"]), true})

          "Stop" ->
            %{nil => {if(event["background"], do: [:background], else: []), true}}

          name when name in ~w(result UserPromptSubmit SessionStart) ->
            %{}

          _ ->
            open
        end
      end)

    Enum.any?(open, fn {_, {ids, _}} -> ids != [] end)
  end

  @doc "Since when the program waits for another person or a check, in seconds, or nil."
  def waits_since(events) do
    events
    |> Enum.filter(&(&1["event"] == "program"))
    |> Enum.reverse()
    |> Enum.take_while(&(&1["result"]["status"] == 10))
    |> List.last()
    |> then(&(&1 && &1["at"]))
  end

  @doc """
  The error of Claude Code that ended the last turn, or nil. `count` says how many turns ended with
  one and without work between them.
  """
  def trouble(events) do
    events =
      events
      |> Enum.reject(& &1["agent"])
      |> Enum.filter(&(&1["event"] in ~w(result PostToolUse UserPromptSubmit)))
      |> Enum.reverse()

    with [%{"event" => "result", "error" => _} = event | _] <- events do
      turns = Enum.take_while(events, &(&1["event"] in ~w(result UserPromptSubmit)))
      Map.put(event, "count", Enum.count(turns, &(&1["event"] == "result")))
    else
      _ -> nil
    end
  end

  defp apply_event(%{"event" => "step"} = event, changes, _place),
    do: Map.merge(changes, %{step: event["step"], step_text: event["text"]})

  defp apply_event(%{"event" => "failed"} = event, changes, _place),
    do: Map.merge(changes, %{state: "failed", message: event["text"]})

  defp apply_event(%{"event" => "result"} = event, changes, "step"),
    do: Map.merge(changes, %{state: "waits", message: event["text"]})

  defp apply_event(%{"event" => event}, changes, "step") when event in @step, do: changes

  defp apply_event(%{"event" => event} = data, changes, _place)
       when event in ~w(Stop StopFailure) and not is_map_key(data, "agent"),
       do: Map.merge(changes, %{state: "waits", message: data["text"]})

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
