defmodule Koba.Work.Story do
  @moduledoc """
  What each step of a run did and decided, for the page of the ticket. It changes nothing. See
  `docs/specs/k23-steps-to-the-end.md`.
  """

  import Ecto.Query, only: [from: 2]

  alias Koba.Repo
  alias Koba.Tickets.Progress
  alias Koba.Work.{Attempts, Decision, Evidence, Questions}

  @doc "The steps, the current attempt, and the open questions of a run with steps, or nil."
  def read(%{mode: "steps"} = run) do
    decisions = Repo.all(from(d in Decision, where: d.run_id == ^run.id, order_by: d.id))
    build(run, Attempts.list(run), decisions, Questions.all(run))
  end

  def read(_run), do: nil

  @doc "The same from its parts. A step that the owner started again counts from its new attempt."
  def build(run, attempts, decisions, questions) do
    valid = Enum.reject(attempts, & &1.old)
    {open, closed} = Enum.split_with(questions, &(&1.state == "open"))
    answers = Enum.filter(closed, &(&1.state == "answered"))
    first = attempts |> Enum.map(& &1.step) |> Enum.min(fn -> 1 end)

    last =
      if finished?(run),
        do: 20,
        else: valid |> Enum.map(& &1.step) |> Enum.max(fn -> 0 end)

    steps =
      for {number, name} <- Progress.steps() do
        tries = Enum.filter(attempts, &(&1.step == number))
        current = tries |> Enum.reject(& &1.old) |> List.last()
        ids = for attempt <- tries, not attempt.old, do: attempt.id

        %{
          number: number,
          name: name,
          state: number |> state(current, answers, first, last) |> working(run),
          attempt: current,
          tries: Enum.map(tries, &{Attempts.label(attempts, &1), &1}),
          summary: summary(current),
          decisions: Enum.filter(decisions, &(&1.attempt_id in ids)),
          answers: if(number == 4, do: answers, else: [])
        }
      end

    %{
      steps: steps,
      current: Attempts.open(attempts),
      questions: open,
      # The first step that needs an answer. The steps before it go on.
      needed_step:
        open |> Enum.map(& &1.needed_step) |> Enum.reject(&is_nil/1) |> Enum.min(fn -> nil end),
      koba?: Enum.any?(open, &Evidence.koba?/1)
    }
  end

  # Koba gives this state only at the end, when no question is open.
  defp finished?(run), do: run.state == "waits" and run.step == 20

  defp state(4, nil, [_ | _], _first, _last), do: "answered"
  defp state(number, nil, _answers, first, _last) when number < first, do: "before"
  defp state(number, nil, _answers, _first, last) when number < last, do: "not_needed"
  defp state(20, nil, _answers, _first, 20), do: "not_needed"
  defp state(_number, nil, _answers, _first, _last), do: "later"
  defp state(_number, attempt, _answers, _first, _last), do: attempt.state

  # The hooks of a headless session change the run at once, and its attempt only at the end.
  defp working("starting", %{state: "working"}), do: "working"
  defp working(state, _run), do: state

  # The message of step 20 is the full report, and the page shows it in another place.
  defp summary(nil), do: nil
  defp summary(attempt), do: (attempt.handoff || %{})["summary"] || attempt.message
end
