defmodule Koba.Tickets.Progress do
  @moduledoc """
  The step of a ticket, from 1 (backlog) to 20 (published and reported).

  The board status gives the step when it names one. For the other statuses, the
  local work gives it, and then the stage of the merged work. See
  `docs/specs/k4-steps.md` and `docs/specs/k11-flow.md`.
  """

  alias Koba.Flow

  @names [
    "Backlog",
    "Triage",
    "Requirements and spec",
    "Questions",
    "Plan",
    "Started",
    "Tests and code",
    "Committed on a branch",
    "Local checks",
    "Review",
    "Corrections",
    "Push to main",
    "On main",
    "Automated tests",
    "Test by a person",
    "Release",
    "Deploy",
    "Store approval",
    "Acceptance on the real system",
    "Published and reported"
  ]
  @steps Enum.with_index(@names, &{&2 + 1, &1})

  @by_status %{
    "Needs spec" => 3,
    "Awaiting decision" => 4,
    "Account setup" => 4,
    "Budget approval" => 4,
    "In review" => 10,
    "Push queue" => 12,
    "Automated testing" => 14,
    "Manual testing" => 15,
    "Awaiting release" => 16,
    "Awaiting deploy" => 17,
    "Deploy hold" => 17,
    "Approval process" => 18,
    "In QA" => 19,
    "Done" => 20
  }

  # These can occur at each step.
  @no_step [
    "In Progress",
    "Stale",
    "Blocked",
    "Waiting on issue",
    "Testing block",
    "Machine block",
    "Runner block",
    "Quarantine",
    "Credential lock",
    "Permission block"
  ]

  @statuses Map.keys(@by_status) ++ ["Todo" | @no_step]

  def steps, do: @steps

  @doc "The board statuses that Koba knows."
  def statuses, do: @statuses

  @doc """
  `work` is the local work of the ticket, from `Koba.Workspace.Local.ticket_work/4`.
  `place` is how far its merged work is, from `Koba.Flow`, or nil.
  """
  def at(status, _work, _place) when is_map_key(@by_status, status),
    do: step(@by_status[status], "The board status is #{status}.")

  def at("Todo", work, _place),
    do: from_work(work) || step(1, "The board status is Todo, and there is no local work.")

  def at(nil, work, place) do
    from_work(work) || merged(place) ||
      step(1, "The ticket has no board status, and Git shows no work for it.")
  end

  def at(status, work, place) when status in @no_step do
    from_work(work) || merged(place) ||
      step(6, "The board status is #{status}, and Git shows no commit yet.")
  end

  def at(_status, _work, _place), do: nil

  defp merged(nil), do: nil

  defp merged(place) do
    what =
      case place.from do
        :pulls -> "The merged work is #{Flow.text(place)}"
        :commits -> "A commit that names this ticket is #{Flow.text(place)}"
      end

    case place.kind do
      :production -> step(19, "#{what}, and no local work is left.")
      :main -> step(13, "#{what}, and no local work is left.")
      _ -> step(12, "#{what}, and not on the main branch yet.")
    end
  end

  defp from_work(work) do
    commits = work |> Enum.map(& &1["commits"]) |> Enum.sum()
    changes = work |> Enum.map(& &1["changes"]) |> Enum.sum()

    cond do
      commits > 0 -> step(8, "Local branches have #{count(commits, "commit")} not merged yet.")
      changes > 0 -> step(7, "A worktree has #{count(changes, "changed file")}.")
      true -> nil
    end
  end

  defp count(1, word), do: "1 #{word}"
  defp count(number, word), do: "#{number} #{word}s"

  @doc "The step with this number, and why the ticket is there."
  def step(number, reason),
    do: %{number: number, name: Enum.at(@names, number - 1), reason: reason}
end
