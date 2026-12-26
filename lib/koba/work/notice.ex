defmodule Koba.Work.Notice do
  @moduledoc """
  Tells the owner one time that a run with steps stopped: it needs an answer, it failed, or it is done.
  The text never has words of the ticket, because its repository can be private.
  """

  import Ecto.Query, only: [from: 2]

  alias Koba.Repo
  alias Koba.Tasks.Watcher
  alias Koba.Work.{Attempts, Question, Run}

  @doc "`kind` is `:question`, `:asks` for a question in the terminal, `:failed`, or `:done`."
  def stopped(run, kind) do
    # An answer to one of two questions leaves the same stop, and it needs no second notification.
    attempts = length(Attempts.list(run))
    question = Repo.one(from(q in Question, where: q.run_id == ^run.id, select: max(q.id)))
    key = "#{kind}:#{attempts}:#{question}"

    # Two processes can see the same stop, and only one of them changes the row.
    new = from(r in Run, where: r.id == ^run.id and (is_nil(r.told) or r.told != ^key))
    {count, _} = Repo.update_all(new, set: [told: key])
    if count == 1, do: show(run, text(kind, run.step))
    :ok
  end

  @doc "Shows a notification with the repository and the number. The caller does not wait for it."
  def show(run, text) do
    title = "Koba: #{run.repository} #{run.number}"
    Task.Supervisor.start_child(Koba.Work.Programs, fn -> Watcher.tell(title, text) end)
  end

  defp text(:done, _step), do: "All steps are done."
  defp text(:failed, nil), do: "The run stopped with an error."
  defp text(:failed, step), do: "Step #{step} stopped with an error."
  defp text(:asks, step), do: "The terminal of step #{step} asks something."
  defp text(:question, step), do: "Step #{step} needs your answer."
end
