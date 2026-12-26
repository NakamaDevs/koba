defmodule Koba.BoardTest do
  use ExUnit.Case, async: true

  alias Koba.Board
  alias Koba.Tickets.{Finding, Progress}
  alias Koba.Work.Run

  @at ~U[2026-12-26 10:00:00Z]
  @text %Finding{state: :waiting_answer, rule: "owner_action", quote: "x", waiting_for: :person}

  defp ticket(finding \\ @text, step \\ 6),
    do: %{
      repository: "Example/repo",
      number: 1,
      finding: finding,
      step: Progress.step(step, "Synthetic")
    }

  defp run(state, step),
    do: %Run{repository: "example/repo", number: "1", state: state, step: step, changed_at: @at}

  defp work(run, asking \\ []) do
    id = {"example/repo", "1"}
    asks = %{run: run, questions: asking, texts: ["Which format?"]}
    active = if run.finished_at, do: %{}, else: %{id => run}
    %{active: active, asking: if(asking == [], do: %{}, else: %{id => asks})}
  end

  defp state(work, ticket \\ ticket()) do
    finding = Board.with_agent(ticket, work).finding
    {finding.state, finding.waiting_for}
  end

  test "K1-AC9 the step of an agent that works decides" do
    for {steps, state} <- [
          {1..5, :clarifying},
          {6..9, :building},
          {10..14, :verifying},
          {[15, 19, 20], :accepting},
          {16..18, :releasing}
        ],
        step <- steps do
      # The step of the ticket is the further one, as on the page.
      assert {step, state(work(run("working", step)), ticket(@text, 1))} ==
               {step, {state, :agent}}
    end

    assert state(work(run("starting", nil))) == {:building, :agent}
    assert state(work(run("working", nil)), %{ticket() | step: nil}) == {:clarifying, :agent}
  end

  test "K1-AC9 only an open question of the agent is waiting answer" do
    unknown = ticket(%Finding{state: :unknown, rule: "no_rule_matched"})
    assert state(work(run("waits", 7), [:question]), unknown) == {:waiting_answer, :person}
    assert state(work(run("asks", 7)), unknown) == {:waiting_answer, :person}

    # Koba started again, and the question is still open.
    interrupted = %{run("interrupted", 7) | finished_at: @at}
    assert state(work(interrupted, [:question]), unknown) == {:waiting_answer, :person}

    finding = Board.with_agent(unknown, work(run("waits", 7), [:question])).finding
    assert finding.quote == "The agent has an open question."
    assert finding.since == @at
  end

  test "K1-AC14 an agent that stopped waits for a person, and at step 20 it is done" do
    assert state(work(run("waits", 11))) == {:verifying, :person}
    assert state(work(run("waits", 15))) == {:accepting, :person}
    assert state(work(run("failed", 7))) == {:building, :person}
    assert state(work(run("waits", 20))) == {:done, nil}
  end

  test "K1-AC10 a ticket that is done stays done" do
    done = ticket(%Finding{state: :done, rule: "board_status"}, 20)
    assert state(work(run("waits", 11)), done) == {:done, nil}
    assert state(work(run("waits", 11), [:question]), done) == {:done, nil}
  end

  test "a ticket without an agent keeps its state" do
    assert Board.with_agent(ticket(), %{active: %{}, asking: %{}}) == ticket()
  end
end
