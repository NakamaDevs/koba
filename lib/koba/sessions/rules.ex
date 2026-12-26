defmodule Koba.Sessions.Rules do
  @moduledoc """
  The rules that put the records of a transcript in groups. See "Filters and counts" in
  `docs/specs/k26-sessions.md`. A change of a rule needs a new `version/0`, so that Koba reads
  the saved sessions again.
  """

  @title 120

  # Claude Code writes these texts, and no person typed them as a prompt.
  @injected ~r/\A\s*(?:<(?:command-(?:message|name|args)|local-command-[a-z]+|bash-(?:input|stdout|stderr)|task-notification|system-reminder)>|\[Request interrupted by user)/

  # The program at the start of a command, also after `&&`, a variable, or a path.
  @entire ~r/(?:\A|[;&|(\n`])\s*(?:\w+=\S*\s+)*(?:[^\s;&|()`]*\/)?entire(?=[\s;&|)`]|\z)/

  # Records of Claude Code about its own work. They have nothing to read.
  @quiet ~w(
    agent-name agent-setting ai-title api-request api-request-blob api-request-route
    api-request-shape atis-latch attachment call-started cost-state custom-title
    data-flow-records derived-from file-history-delta file-history-snapshot last-prompt mode
    permission-mode pr-link progress queue-operation session-owner summary system tag tools-used
  )

  def version, do: 1

  @doc "`:prompt` or `:runtime` for a message with this text. The first rule that fits wins."
  def message(record, text) do
    case record do
      %{"origin" => %{"kind" => "human"}} -> :prompt
      %{"origin" => %{"kind" => kind}} when kind != nil -> :runtime
      %{"isMeta" => true} -> :runtime
      %{"isCompactSummary" => true} -> :runtime
      _ -> if text =~ @injected, do: :runtime, else: :prompt
    end
  end

  @doc "The group of a tool call, or `:subagent`. `Task` is the old name of `Agent`."
  def group(name) when name in ~w(Agent Task), do: :subagent
  def group(name) when name in ~w(Write Edit NotebookEdit), do: :edits
  def group("Bash"), do: :bash
  def group("Read"), do: :read
  def group("Skill"), do: :skills
  def group(_name), do: :other

  @doc "True for a call that uses Entire."
  def entire?("Bash", %{"command" => command}) when is_binary(command), do: command =~ @entire

  def entire?("Skill", %{"skill" => skill}) when is_binary(skill),
    do: skill |> String.downcase() |> String.contains?("entire")

  def entire?(_name, _input), do: false

  @doc "True for a type of record that Koba knows and does not show."
  def quiet?(type), do: type in @quiet

  @doc "One line with at most #{@title} characters, or nil for an empty text."
  def title(text) do
    title =
      text
      |> String.replace(~r/[\s\x00-\x1f\x7f]+/u, " ")
      |> String.trim()
      |> String.codepoints()
      |> Enum.take(@title)
      |> Enum.join()
      |> String.trim_trailing()

    if title != "", do: title
  end
end
