defmodule Koba.Work.Evidence do
  @moduledoc """
  Makes the input of the programs of a step from the attempts of a run: the parts of the earlier
  steps, and for an action also what `priv/work/gate.pl` checks. See
  `docs/specs/k23-steps-to-the-end.md`.
  """

  alias Koba.{Observer, Repo, Trackers, Workspace}
  alias Koba.Tasks.{Catalog, Checks}
  alias Koba.Work.{Attempts, Handoff, Questions}

  # The steps that act outside the worktree.
  @acts [12, 16, 17]
  @good ~w(done nothing_to_do changes_needed)
  # Only these can change after the review, because a release writes its version there.
  @version_files ~r{(?:\A|/)(?:CHANGELOG(?:\.\w+)?|VERSION|version\.\w+|mix\.exs|package(?:-lock)?\.json|Cargo\.(?:toml|lock)|pubspec\.yaml|pyproject\.toml)\z}
  # The text of a ticket goes through the arguments of a program, which have a limit.
  @text 30_000

  def acts?(step), do: step in @acts

  @doc "The newest handoff of each step. The answers of the owner are the decisions of step 4."
  def handoffs(run, attempts) do
    answers =
      for question <- Questions.all(run),
          question.state == "answered",
          not koba?(question),
          do: %{
            "text" => "#{question.parts["question"]} The owner: #{question.answer}",
            "evidence" => []
          }

    handoffs = Attempts.handoffs(attempts)
    if answers == [], do: handoffs, else: Map.put(handoffs, 4, %{"decisions" => answers})
  end

  def koba?(question), do: String.starts_with?(question.reason || "", "koba:")

  @doc """
  What `program.pl` gets as `input.json`. `acting` has the programs of the repository that push,
  release, or deploy.
  """
  def input(run, step, attempts, default_branch, acting) do
    handoffs = handoffs(run, attempts)

    input = %{
      step: step,
      ticket: ticket(run, step),
      branch: run.branch,
      default_branch: default_branch,
      parts:
        for({from, %{} = part} <- Handoff.for_step(step, handoffs), into: %{}, do: {from, part})
    }

    cond do
      step == 1 ->
        Map.put(input, :others, others(run))

      step in [9, 14] ->
        Map.put(input, :checks, checks(run.repository))

      step == 20 ->
        Map.put(input, :proofs, proofs(attempts))

      acts?(step) ->
        input
        |> Map.merge(gate(run, step, attempts, handoffs, default_branch))
        |> Map.put(:action_programs, acting)

      true ->
        input
    end
  end

  defp ticket(run, step) do
    ticket = %{number: run.number, reference: reference(run.number), title: run.title}
    if step == 1, do: Map.merge(ticket, text(run)), else: ticket
  end

  defp reference(number), do: if(number =~ ~r/\A\d+\z/, do: "##{number}", else: number)

  # Without the text, the steps that need it can still read the ticket by themselves.
  defp text(run) do
    read = Application.get_env(:koba, :read_ticket, &Trackers.ticket/3)

    case read.(run.repository, run.number, Workspace.config()) do
      {:ok, ticket} ->
        comments =
          ticket.comments
          |> Enum.reverse()
          |> Enum.reduce({[], @text}, fn comment, {kept, left} ->
            body = cut(comment.body || "", left)
            {[%{author: comment.author, body: body} | kept], left - byte_size(body)}
          end)
          |> elem(0)
          |> Enum.reject(&(&1.body == ""))

        %{title: ticket.title, body: cut(ticket.body || "", @text), comments: comments}

      {:error, reason} ->
        %{
          body:
            "Koba could not read the ticket: #{Koba.Tasks.message(reason)}. Read it yourself.",
          comments: []
        }
    end
  end

  defp cut(text, size) when byte_size(text) <= size, do: text

  defp cut(text, size) when size > 0,
    do: (text |> binary_part(0, size) |> String.replace_invalid("")) <> " [cut]"

  defp cut(_text, _size), do: ""

  defp others(run) do
    for ticket <- Observer.report(run.repository).tickets,
        to_string(ticket.number) != run.number,
        do: %{reference: reference(to_string(ticket.number)), title: ticket.title}
  end

  @doc "The checks that a repository defines (K13), as its default branch has them."
  def checks(repository) do
    row =
      Enum.find(
        Repo.all(Catalog),
        &(String.downcase(&1.repository) == String.downcase(repository))
      )

    for step <- Checks.steps(["checks"], (row && row.tasks) || []), do: step["name"]
  end

  defp proofs(attempts) do
    for {step, %{proof: %{"action" => _} = proof}} <- Attempts.valid(attempts),
        acts?(step),
        into: %{},
        do: {step, Map.take(proof, ~w(action commit result owner conditions))}
  end

  @doc """
  The commit from which the branch started before the first push. After it, the main branch has the
  work, so it does not show any more what the ticket changed.
  """
  def first_base(attempts) do
    Enum.find_value(attempts, fn attempt ->
      if attempt.step == 12 and attempt.state in @good and not attempt.old,
        do: attempt.proof["base"]
    end)
  end

  @doc """
  If the change is the one that the last review saw, except for the files of a version. A review with
  a finding is never valid, also when step 11 changed nothing.
  """
  def review_valid?(attempts) do
    valid = Attempts.valid(attempts)
    checked = digests(valid[9])
    reviewed = if match?(%{state: "done"}, valid[10]), do: digests(valid[10])
    version = version_files(attempts)

    checked != nil and reviewed != nil and
      Map.drop(checked, version) == Map.drop(reviewed, version)
  end

  defp digests(%{proof: %{"review" => %{"files" => files}}}), do: files
  defp digests(_), do: nil

  defp gate(run, step, attempts, handoffs, default_branch) do
    counted = Enum.reject(attempts, & &1.old)
    corrected = Enum.filter(counted, &(&1.step in [7, 9, 11] or &1.kind == "fix"))
    good = Enum.filter(corrected, &(&1.handoff != nil and &1.state in @good))

    %{
      base: "refs/remotes/origin/#{default_branch}",
      first_base: first_base(attempts),
      criteria: (handoffs[3] || %{})["criteria"] || [],
      # An earlier proof still counts. The check looks at each one again.
      evidence: Enum.flat_map(good, &(&1.handoff["evidence"] || [])),
      owner_results: owner_results(step, handoffs),
      owner_yes: owner_yes(run, attempts),
      checks: last_checks(counted),
      review: review(counted),
      planned: Enum.flat_map([3, 5], &((handoffs[&1] || %{})["files"] || [])),
      decided:
        for(
          attempt <- good,
          decision <- attempt.handoff["decisions"] || [],
          file <- decision["evidence"] || [],
          do: file
        ),
      version_files: version_files(attempts)
    }
  end

  defp version_files(attempts) do
    for %{step: 16, kind: "claude", old: false, handoff: %{"files" => files}} <- attempts,
        file <- files,
        file =~ @version_files,
        uniq: true,
        do: file
  end

  # The test of the owner comes after the push to the main branch, and before a release.
  defp owner_results(step, handoffs) do
    tested? = match?(%{"result" => "done"}, handoffs[15])

    for %{"id" => id, "owner" => true} <- (handoffs[3] || %{})["criteria"] || [],
        tested? or step == 12,
        into: %{},
        do:
          {id,
           if(tested?, do: "the result of the owner", else: "the owner tests this in step 15")}
  end

  defp owner_yes(run, attempts) do
    run
    |> Questions.all()
    |> Enum.filter(&(&1.reason == "koba:evidence" and &1.answer == "Do it"))
    |> List.last()
    |> case do
      nil ->
        nil

      question ->
        Enum.find(attempts, &(&1.id == question.attempt_id)).proof |> Map.take(~w(action commit))
    end
  end

  defp last_checks(counted) do
    with %{proof: %{"status" => status} = proof} <-
           counted |> Enum.filter(&(&1.step == 9 and &1.kind == "program")) |> List.last() do
      names = for %{"program" => name} <- proof["programs"] || [], do: name

      %{
        commit: proof["commit"],
        clean: proof["clean"],
        passed: status == 0,
        names: names,
        none: names == ["koba:checks"] and proof["output"] =~ "This repository has no checks."
      }
    else
      _ -> nil
    end
  end

  defp review(counted) do
    with %{handoff: %{} = handoff, proof: %{"review" => review}} <-
           counted |> Enum.filter(&(&1.step == 10 and &1.state in @good)) |> List.last() do
      Map.merge(review, Map.take(handoff, ~w(findings data)))
    else
      _ -> nil
    end
  end
end
