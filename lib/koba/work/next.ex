defmodule Koba.Work.Next do
  @moduledoc """
  Says what comes after the last attempt of a run. It reads and writes nothing. See
  `docs/specs/k23-steps-to-the-end.md`.
  """

  alias Koba.Work.Attempts

  @corrections 3
  @reviews 3
  @returns 2
  @attempts 40
  @open ~w(starting working)
  @good ~w(done nothing_to_do not_needed)

  @type decision ::
          {:start, 1..20}
          | {:claude, 1..20}
          | {:fix, 1..20}
          | {:ask, atom(), 1..20, String.t()}
          | {:wait, :agent | :questions | :person | :stopped}
          | :done

  @doc """
  `attempts` are in the order of their start. The options:

    * `:not_needed` - the steps that have no work for this ticket
    * `:needed_steps` - for each open question, the first step that needs its answer
    * `:review_valid?` - if the last review is still for this change
    * `:from` - how many attempts there were when the owner last said "go on". The limits count
      only the later ones
  """
  @spec after_last([struct()], keyword()) :: decision()
  def after_last(attempts, options \\ []) do
    counted = attempts |> Enum.drop(options[:from] || 0) |> Enum.reject(& &1.old)
    last = List.last(attempts)

    decision =
      cond do
        last == nil ->
          forward(0, attempts, options)

        last.old ->
          {:start, attempts |> Enum.filter(& &1.old) |> Enum.min_by(& &1.step) |> Map.get(:step)}

        last.state in @open ->
          {:wait, :agent}

        last.state == "waits" ->
          {:wait, :person}

        last.state == "stopped" ->
          {:wait, :stopped}

        stuck?(last) and stuck_before?(last, counted) ->
          {:ask, :failure, last.step, "Step #{last.step} did not end two times. #{last.message}"}

        match?(%{"refused" => true}, last.proof) ->
          {:ask, :refused, last.step, "A rule stops step #{last.step}. #{last.message}"}

        last.kind == "fix" ->
          after_fix(last)

        # Claude prepared the version, and now the program can release it.
        last.step == 16 and last.kind == "claude" and last.state in @good and
            handed_over(attempts) != [] ->
          {:start, 16}

        last.state in @good ->
          forward(last.step, attempts, options)

        last.state == "changes_needed" ->
          after_review(counted)

        last.state == "base" ->
          after_base(last, counted)

        last.state == "returned" ->
          after_return(last, counted)

        # The program found work that only Claude can do.
        last.state == "handed_over" ->
          after_handing_over(last, counted)

        last.state == "failed" ->
          after_failure(last, counted)
      end

    decision |> limit(length(counted)) |> questions(options[:needed_steps] || [])
  end

  # The tests of the server were for a commit that the correction replaces.
  defp after_fix(%{step: 14, state: "done"}), do: {:start, 9}
  # The program runs again, also when the correction says that it failed. Its status decides.
  defp after_fix(last), do: {:start, last.step}

  # The program of the release gives its step to Claude again when the version is still wrong.
  defp after_handing_over(last, counted) do
    count = length(handed_over(counted))

    if last.step == 16 and count > @corrections,
      do: {:ask, :failure, 16, "Claude prepared the release #{count - 1} times. #{last.message}"},
      else: {:claude, last.step}
  end

  defp handed_over(attempts),
    do: Enum.filter(attempts, &(&1.step == 16 and &1.state == "handed_over" and not &1.old))

  defp forward(from, attempts, options) do
    valid = Attempts.valid(attempts)

    step =
      cond do
        # A correction is a change, so it needs a commit, the checks, and a review.
        from == 11 -> 8
        # The work exists already, and only its base is new.
        from == 6 and match?(%{state: "done"}, valid[7]) -> 9
        from == 9 and options[:review_valid?] == true and valid[10] != nil -> 12
        # The review has no finding.
        from == 10 -> 12
        true -> from + 1
      end

    cond do
      step > 20 -> :done
      step in (options[:not_needed] || []) -> forward(step, attempts, options)
      true -> {:start, step}
    end
  end

  defp after_review(counted) do
    reviews = Enum.count(counted, &(&1.state == "changes_needed"))

    if reviews >= @reviews,
      do: {:ask, :reviews, 11, "#{reviews} reviews found defects."},
      else: {:start, 11}
  end

  defp after_base(last, counted) do
    if Enum.count(counted, &(&1.state == "base")) > @corrections,
      do: {:ask, :base, last.step, "The main branch changes faster than the checks run."},
      else: {:start, 6}
  end

  defp after_return(last, counted) do
    [missing | _] = last.proof["missing"]
    same = Enum.count(counted, &(&1.state == "returned" and reason(&1) == missing["name"]))

    cond do
      # No step can correct this.
      missing["step"] == nil -> {:ask, :evidence, last.step, missing["text"]}
      same > @returns -> {:ask, :evidence, last.step, missing["text"]}
      true -> {:start, missing["step"]}
    end
  end

  defp reason(attempt), do: attempt.proof["missing"] |> hd() |> Map.get("name")

  defp stuck?(attempt), do: match?(%{"stuck" => true}, attempt.proof)

  defp stuck_before?(last, counted) do
    counted
    |> Enum.reverse()
    |> Enum.take_while(&(&1.step == last.step))
    |> Enum.count(&(&1.kind == last.kind and stuck?(&1)))
    |> Kernel.>(1)
  end

  # The failures of this step since it last ended well.
  defp after_failure(last, counted) do
    failures =
      counted
      |> Enum.reverse()
      |> Enum.take_while(&(&1.step == last.step))
      |> Enum.count(&(&1.kind == last.kind and &1.state == "failed"))

    text = "Step #{last.step} failed #{failures} times. #{last.message}"

    cond do
      # Claude cannot correct a program that only waits, so it starts again.
      stuck?(last) -> {:start, last.step}
      last.kind == "program" and failures > @corrections -> {:ask, :failure, last.step, text}
      last.kind == "program" -> {:fix, last.step}
      failures > 1 -> {:ask, :failure, last.step, text}
      true -> {:start, last.step}
    end
  end

  defp limit({kind, step}, count) when kind in [:start, :claude, :fix] and count >= @attempts,
    do: {:ask, :limit, step, "Koba started #{count} attempts for this ticket."}

  defp limit(decision, _count), do: decision

  # A question stops only the first step that needs its answer.
  defp questions({kind, step} = decision, needed) when kind in [:start, :claude, :fix],
    do: if(Enum.any?(needed, &(&1 <= step)), do: {:wait, :questions}, else: decision)

  defp questions(decision, _needed), do: decision
end
