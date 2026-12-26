defmodule Koba.NextTest do
  use ExUnit.Case, async: true

  alias Koba.Work.{Attempt, Next}

  # `{step, state}`, `{step, state, kind}`, or `{step, "returned", condition}`.
  defp attempts(list) do
    for {item, position} <- Enum.with_index(list, 1) do
      {step, state, kind, proof} =
        case item do
          {step, "returned", missing} -> {step, "returned", "program", %{"missing" => [missing]}}
          {step, state, kind} -> {step, state, kind, nil}
          {step, state} -> {step, state, "claude", nil}
        end

      %Attempt{position: position, step: step, state: state, kind: kind, proof: proof}
    end
  end

  defp next(list, options \\ []), do: list |> attempts() |> Next.after_last(options)
  defp done(steps), do: Enum.map(steps, &{&1, "done"})

  test "K23-AC8 K23-AC9 from step 1 to 20 without a question" do
    not_needed = [4, 15, 18]

    steps =
      Stream.unfold([], fn list ->
        case next(list, not_needed: not_needed) do
          {:start, step} -> {step, list ++ [{step, "done"}]}
          :done -> nil
        end
      end)

    assert Enum.take(steps, 30) == [1, 2, 3, 5, 6, 7, 8, 9, 10, 12, 13, 14, 16, 17, 19, 20]
  end

  test "K23-AC2 nothing starts while an attempt works, waits, or is stopped" do
    assert next([{7, "working"}]) == {:wait, :agent}
    assert next([{12, "waits"}]) == {:wait, :person}
    assert next([{7, "stopped"}]) == {:wait, :stopped}
  end

  test "K23-AC6 K23-AC7 a program gets three corrections" do
    pair = [{9, "failed", "program"}, {9, "done", "fix"}]
    assert next([{9, "failed", "program"}]) == {:fix, 9}
    assert next(pair) == {:start, 9}
    three = pair ++ pair ++ pair
    assert next(three) == {:start, 9}
    assert {:ask, :failure, 9, _} = next(three ++ [{9, "failed", "program"}])

    # The count starts again after a good end.
    assert next(three ++ [{9, "done", "program"}, {10, "done"}, {9, "failed", "program"}]) ==
             {:fix, 9}
  end

  test "a program gives its step to Claude, and the next step follows" do
    over = {8, "handed_over", "program"}
    assert next([over]) == {:claude, 8}
    assert next([over, {8, "done"}]) == {:start, 9}
    assert next([over, {8, "failed"}]) == {:start, 8}
    assert next([over], needed_steps: [8]) == {:wait, :questions}
  end

  test "K23-AC37 K23-AC39 an attempt that did not end starts one more time" do
    for kind <- ~w(program claude) do
      [first, second] = attempts([{9, "failed", kind}, {9, "failed", kind}])
      first = %{first | proof: %{"stuck" => true}}
      assert Next.after_last([first]) == {:start, 9}
      second = %{second | proof: %{"stuck" => true}}
      assert {:ask, :failure, 9, text} = Next.after_last([first, second])
      assert text =~ "did not end two times"
      # The owner said "go on", so the count starts again.
      assert Next.after_last([first, second], from: 1) == {:start, 9}
    end
  end

  test "K23-AC45 a rule stops the step, so Koba asks at once" do
    [last] = attempts([{12, "failed", "program"}])
    last = %{last | proof: %{"refused" => true}, message: "The route needs an approval."}
    assert {:ask, :refused, 12, text} = Next.after_last([last])
    assert text == "A rule stops step 12. The route needs an approval."
  end

  test "a Claude step that failed starts one more time" do
    assert next([{7, "failed"}]) == {:start, 7}
    assert {:ask, :failure, 7, _} = next([{7, "failed"}, {7, "failed"}])
  end

  test "K23-AC12 K23-AC21 findings go to step 11, then 8, 9, and 10 again" do
    assert next([{10, "changes_needed"}]) == {:start, 11}
    assert next([{10, "changes_needed"}, {11, "done"}]) == {:start, 8}
    round = [{10, "changes_needed"}] ++ done([11, 8, 9])
    assert next(round) == {:start, 10}
    assert next(round ++ round ++ [{10, "done"}]) == {:start, 12}
    assert {:ask, :reviews, 11, _} = next(round ++ round ++ [{10, "changes_needed"}])
  end

  test "K23-AC10 K23-AC11 missing evidence goes back, and the third time to the owner" do
    criterion = %{"name" => "criteria", "step" => 7, "text" => "No evidence for K1-AC2"}
    commit = %{"name" => "checks", "step" => 9, "text" => "Another commit"}
    back = [{12, "returned", criterion}]
    assert next(back) == {:start, 7}
    assert next([{12, "returned", commit}]) == {:start, 9}

    round = back ++ done(7..10)
    assert next(round ++ back) == {:start, 7}
    assert {:ask, :evidence, 12, "No evidence for K1-AC2"} = next(round ++ round ++ back)
    # Another reason has its own count.
    assert next(round ++ round ++ [{12, "returned", commit}]) == {:start, 9}
  end

  test "K23-AC19 only the owner can say yes to a change that destroys data" do
    data = %{"name" => "data", "reason" => "destroys_data", "text" => "Removes data"}
    assert next([{12, "returned", data}]) == {:ask, :evidence, 12, "Removes data"}
  end

  test "a new base needs new checks, and a new review only for another change" do
    list = done(5..10) ++ [{12, "base", "program"}]
    assert next(list) == {:start, 6}
    assert next(list ++ [{6, "done"}]) == {:start, 9}
    assert next(list ++ done([6, 9]), review_valid?: true) == {:start, 12}
    assert next(list ++ done([6, 9]), review_valid?: false) == {:start, 10}
  end

  test "K23-AC17 a question stops only the first step that needs it" do
    assert next(done([3]), not_needed: [4], needed_steps: [7]) == {:start, 5}
    assert next(done([3, 5]), needed_steps: [7, 7]) == {:start, 6}
    assert next(done([3, 5, 6]), needed_steps: [7, 9]) == {:wait, :questions}
  end

  test "K23-AC22 the owner goes back" do
    old = done([7, 8, 9]) |> attempts() |> Enum.map(&%{&1 | old: true})
    assert Next.after_last(attempts(done([6])) ++ old) == {:start, 7}
  end

  test "Koba starts 40 attempts by itself, and more after a yes" do
    many = done(List.duplicate(7, 40))
    assert {:ask, :limit, 8, _} = next(many)
    assert next(many, from: 40) == {:start, 8}
  end
end
