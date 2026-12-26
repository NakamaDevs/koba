defmodule Koba.Work.Questions do
  @moduledoc "Keeps the questions of the agents, and says how each one closed."

  import Ecto.Query, only: [from: 2]

  alias Koba.Repo
  alias Koba.Work.{Question, Run}

  @doc "Saves what `Koba.Work.Events.changes/2` found, in its order."
  def record(run, found) do
    Enum.each(found, fn
      {:ask, line, step, parts} ->
        close(earlier(run, line), "replaced", nil)
        rows = parts |> Enum.with_index(1) |> Enum.map(&row(run, line, step, &1))
        Repo.insert_all(Question, rows, on_conflict: :nothing)

      {:close, line, text} ->
        close(earlier(run, line), "terminal", text)
    end)
  end

  defp row(run, line, step, {parts, position}) do
    %{
      run_id: run.id,
      repository: run.repository,
      number: run.number,
      step: step,
      line: line,
      position: position,
      parts: parts,
      state: "open",
      asked_at: now()
    }
  end

  # A late read of an old line must not close a new question.
  defp earlier(run, line), do: from(q in open_of(run), where: q.line < ^line)

  defp open_of(run), do: from(q in Question, where: q.run_id == ^run.id and q.state == "open")

  @doc """
  The open questions, by run. A question opens when the agent stops its turn, so an agent that
  works has none.
  """
  def open do
    from(q in Question,
      join: r in Run,
      on: r.id == q.run_id,
      where: q.state == "open" and r.state not in ~w(starting working asks),
      order_by: [q.asked_at, q.line, q.position],
      select: {r, q}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0).id)
    |> Enum.map(fn {_, [{run, _} | _] = rows} -> {run, Enum.map(rows, &elem(&1, 1))} end)
  end

  @doc "The open questions of this run, also when it works."
  def open(run), do: Repo.all(from(q in open_of(run), order_by: [q.line, q.position]))

  @doc "The last questions of a run that are closed, for the lines below the state."
  def answers(run) do
    last = from(q in Question, where: q.run_id == ^run.id, select: max(q.line))

    Repo.all(
      from(q in Question,
        where: q.run_id == ^run.id and q.state != "open" and q.line in subquery(last),
        order_by: q.position
      )
    )
  end

  @doc "Each question of a ticket, the newest first, with its answer and how it closed."
  def of_ticket(repository, number) do
    Repo.all(from(q in ticket(repository, number), order_by: [desc: q.asked_at, desc: q.id]))
  end

  defp ticket(repository, number) do
    from(q in Question,
      where:
        fragment("lower(?)", q.repository) == ^String.downcase(repository) and
          q.number == ^to_string(number)
    )
  end

  def get(id), do: Repo.get(Question, id)

  def select(question, answer),
    do: question |> Ecto.Changeset.change(selected: answer) |> Repo.update!()

  @doc "The agent has these answers. A read of the message can be first, so the state does not count."
  def answered(answers) do
    for {question, answer} <- answers do
      question
      |> Ecto.Changeset.change(
        state: "answered",
        selected: nil,
        answer: answer,
        closed_by: "answer",
        closed_at: now()
      )
      |> Repo.update!()
    end
  end

  @doc "The agent did not get the message, so these questions are as before it."
  def reopen(questions) do
    for question <- questions do
      Repo.update_all(from(q in Question, where: q.id == ^question.id),
        set: [
          state: "open",
          selected: question.selected,
          answer: nil,
          closed_by: nil,
          closed_at: nil
        ]
      )
    end
  end

  @doc "Closes these questions with the words of the owner."
  def close(questions, by, text) when is_list(questions) do
    ids = Enum.map(questions, & &1.id)
    close(from(q in Question, where: q.id in ^ids), by, text)
  end

  def close(query, by, text) do
    Repo.update_all(query,
      set: [state: "closed", closed_by: by, answer: text, selected: nil, closed_at: now()]
    )
  end

  def close_ticket(repository, number, by),
    do: close(from(q in ticket(repository, number), where: q.state == "open"), by, nil)

  defp now, do: DateTime.utc_now(:second)
end
