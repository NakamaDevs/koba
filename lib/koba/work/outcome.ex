defmodule Koba.Work.Outcome do
  @moduledoc """
  Says what the lines of an attempt mean for its step. It reads and writes nothing. See
  `docs/specs/k23-steps-to-the-end.md`.
  """

  alias Koba.Work.{Events, Handoff}

  @doc """
  Gives nil when there is no new line. Otherwise it gives the changes of the attempt, and what is
  necessary now: nil, `:remind` when the handoff is missing, or `:asks` when the terminal has a
  question. An attempt that ended has `finished_at`.
  """
  def read(text, attempt, place) do
    known = %{seen: attempt.seen, state: attempt.state, step: attempt.step, place: place}

    with %{} = found <- Events.changes(text, known) do
      changes = Map.take(found, [:events, :seen, :message])
      review = Events.last(text, "review")
      proof = if review, do: %{"review" => review["review"]}, else: %{}

      {more, now} =
        if found.state == "failed",
          do: {failed(found.message), nil},
          else: outcome(attempt, found, text)

      proof = Map.merge(proof, more[:proof] || %{})
      more = if proof == %{}, do: more, else: Map.put(more, :proof, proof)
      {Map.merge(changes, more), now}
    end
  end

  @doc "The changes of an attempt that ended without a result."
  def failed(message),
    do: %{state: "failed", message: message, finished_at: DateTime.utc_now(:second)}

  defp outcome(%{kind: "program"} = attempt, _found, text) do
    case Events.last(text, "program") do
      nil -> {%{state: "working"}, nil}
      event -> {program(event["result"], attempt.step), nil}
    end
  end

  defp outcome(attempt, %{state: state}, text) when state in ~w(waits ended) do
    handoff = Events.last(text, "handoff")

    cond do
      handoff -> {claude(handoff["handoff"], attempt.step), nil}
      state == "ended" -> {failed("The session ended without a handoff."), nil}
      attempt.reminded -> {failed("The agent gave no handoff, also after a second request."), nil}
      true -> {%{state: "working", reminded: true}, :remind}
    end
  end

  defp outcome(_attempt, %{state: "asks"}, _text), do: {%{state: "working"}, :asks}
  # A note of the start is not a word of the agent.
  defp outcome(_attempt, %{state: "starting"}, _text), do: {%{}, nil}
  defp outcome(_attempt, _found, _text), do: {%{state: "working"}, nil}

  defp claude(data, step) do
    case Handoff.check(data, step) do
      {:ok, handoff} ->
        # The word of the reviewer does not close an open finding.
        open? = step == 10 and Enum.any?(handoff["findings"], & &1["open"])
        state = if open?, do: "changes_needed", else: handoff["result"]
        done(%{state: state, message: handoff["summary"], handoff: handoff})

      {:error, [error | _]} ->
        failed("The handoff is wrong: #{error}")
    end
  end

  # The status decides, and not the words of the program.
  defp program(result, step) do
    gate = result["proof"] || %{}
    summary = result["handoff"]["summary"]
    status = result["status"]

    # The commit of the proof is the one that the check saw. A merge can have another one.
    proof =
      result
      |> Map.take(~w(status output programs commit clean))
      |> Map.merge(Map.delete(gate, "status"))

    changes = %{message: summary, proof: proof}

    cond do
      gate["result"] == "missing" ->
        done(Map.put(changes, :state, "returned"))

      status == 0 ->
        with {:ok, handoff} <- Handoff.check(result["handoff"], step) do
          given = Map.take(result, ~w(commit version pull_request))

          done(%{
            state: handoff["result"],
            message: result["report"] || summary,
            handoff: Map.merge(handoff, given),
            proof: proof
          })
        else
          {:error, [error | _]} -> failed("The handoff of the program is wrong: #{error}")
        end

      status == 10 ->
        Map.put(changes, :state, "waits")

      # A person asks for changes in the pull request.
      status == 11 and step == 12 ->
        missing = [%{"name" => "person", "step" => 11, "text" => summary}]

        done(
          %{changes | proof: Map.put(proof, "missing", missing)}
          |> Map.put(:state, "returned")
        )

      status == 12 and step in [12, 16] ->
        done(Map.put(changes, :state, "base"))

      status == 20 ->
        done(Map.put(changes, :state, "handed_over"))

      true ->
        done(Map.put(changes, :state, "failed"))
    end
  end

  defp done(changes), do: Map.put(changes, :finished_at, DateTime.utc_now(:second))
end
