defmodule Koba.Tickets.RulesTest do
  use ExUnit.Case, async: true

  alias Koba.Tickets.{Issue, Rules}

  @commented_at ~U[2026-12-15 11:12:00Z]

  defp issue(attrs) do
    struct!(
      %Issue{
        number: 1,
        title: "Synthetic issue",
        url: "https://example.test/issues/1",
        board_status: "In Progress",
        created_at: ~U[2026-12-14 08:00:00Z]
      },
      attrs
    )
  end

  defp comment(body) do
    %{body: body, url: "https://example.test/issues/1#c1", created_at: @commented_at}
  end

  describe "K1-AC1 a ticket that waits for a person" do
    test "a released ticket with an owner check is accepting" do
      body = """
      Mobile 0.7.1 is released.

      This issue stays open until the owner confirms on the phone.
      """

      finding = Rules.infer(issue(comments: [comment(body)]), tags: ["mobile-v0.7.1"])

      assert finding.state == :accepting
      assert finding.waiting_for == :person
      assert finding.since == @commented_at
      assert finding.quote == "This issue stays open until the owner confirms on the phone."
      assert finding.source_url == "https://example.test/issues/1#c1"
    end

    test "the newest comment wins over an older one" do
      old = %{comment("This waits for the owner.") | created_at: ~U[2026-12-10 00:00:00Z]}
      new = comment("Open: the desktop 0.12.0 release.")

      finding = Rules.infer(issue(comments: [new, old]), tags: [])

      assert finding.state == :releasing
    end
  end

  describe "K1-AC2 an unknown state" do
    test "an issue In Progress with no trace is unknown" do
      finding = Rules.infer(issue([]), tags: [])

      assert finding.state == :unknown
      assert finding.waiting_for == nil
      assert finding.quote == nil
    end

    test "a comment that no rule matches is unknown" do
      finding = Rules.infer(issue(comments: [comment("Thank you for the guide.")]), tags: [])

      assert finding.state == :unknown
    end
  end

  test "K1-AC1 a checklist item is a plan, not a current wait" do
    body = "- [ ] The owner confirms on an iPhone that a link opens."
    assert Rules.infer(issue(body: body), tags: []).state == :unknown
  end

  @features [
    "A message closes open questions with the words of the owner.",
    "The page opens the file of the owner, and nothing is left open for later owners.",
    "The left column has the name of the owner."
  ]

  test "K1-AC12 a sentence about a feature is not a question" do
    for text <- @features do
      assert Rules.infer(issue(body: text), tags: []).state == :unknown
      assert Rules.infer(issue(comments: [comment(text)]), tags: []).state == :unknown
    end

    # In the text of an issue, these are requirements.
    for text <- [
          "The draft stays until the owner adds it.",
          "A release needs a yes of the owner.",
          "When an agent waits for the owner, the page shows it.",
          "The owner must confirm each removal."
        ] do
      assert Rules.infer(issue(body: text), tags: []).state == :unknown
    end
  end

  describe "K1-AC13 a real question in a ticket without an agent" do
    test "a comment asks the owner" do
      for text <- [
            "This waits for the owner.",
            "The owner must decide: CSV or JSON?",
            "This needs a decision of the owner.",
            "It requires a yes from the owner.",
            "Nothing moves until the owner answers.",
            "The ticket stays open until the owner decides.",
            "Open: the owner selects the format.",
            "Open questions for the owner: which format?",
            "There are two open questions for the owner.",
            "One decision is left for the owner.",
            "Left: a decision of the owner."
          ] do
        finding = Rules.infer(issue(comments: [comment(text)]), tags: [])
        assert {text, finding.state, finding.waiting_for} == {text, :waiting_answer, :person}
        assert finding.quote == text
      end
    end

    test "a later comment is the answer" do
      question = %{comment("The owner must decide.") | created_at: ~U[2026-12-10 00:00:00Z]}
      comments = [question, comment("Use CSV.")]
      assert Rules.infer(issue(comments: comments), tags: []).state == :unknown
    end

    test "the text says that this ticket waits" do
      for text <- [
            "This ticket waits for the owner to select a format.",
            "Waits for the owner.",
            "This issue stays open until the owner decides."
          ] do
        assert {text, Rules.infer(issue(body: text), tags: []).state} == {text, :waiting_answer}
      end
    end
  end

  test "K1-AC1 a text that names a release still says that the owner has a check" do
    body = "Mobile 0.7.1 is released. The phone needs a check of the owner."
    finding = Rules.infer(issue(body: body), tags: ["mobile-v0.7.1"])
    assert {finding.state, finding.waiting_for} == {:accepting, :person}
  end

  test "K1-AC10 a ticket that is Done on the board waits for nobody" do
    comments = [comment("**Blocked, 2026-12-23. Waits on: the owner, a check.**")]
    at = ~U[2026-12-24 09:00:00Z]

    finding =
      Rules.infer(issue(board_status: "Done", board_status_at: at, comments: comments), tags: [])

    assert %{state: :done, waiting_for: nil, since: ^at, quote: "Board status: Done"} = finding
  end

  describe "K1-AC5 a ticket that waits for a release" do
    test "names each version that has no tag" do
      body = "Open: the desktop 0.12.0 and mobile 0.8.0 releases."

      finding = Rules.infer(issue(comments: [comment(body)]), tags: ["mobile-v0.8.0"])

      assert finding.state == :releasing
      assert finding.missing_releases == ["desktop-v0.12.0"]
      assert finding.waiting_for == :release
    end

    test "is not releasing when every tag exists" do
      body = "Open: the desktop 0.12.0 release."

      finding = Rules.infer(issue(comments: [comment(body)]), tags: ["desktop-v0.12.0"])

      refute finding.state == :releasing
    end
  end

  test "an issue that nobody started is new" do
    assert Rules.infer(issue(board_status: "Todo"), tags: []).state == :new
  end

  describe "K1-AC8 the board status and the wait line" do
    @status_at ~U[2026-12-23 09:00:00Z]

    defp waiting(status, waits_on) do
      issue(
        board_status: status,
        board_status_at: @status_at,
        comments: [comment("**Blocked, 2026-12-23. Waits on: #{waits_on}.**\n\nNext step: test.")]
      )
    end

    test "a manual test waits for a person since the status change" do
      finding =
        Rules.infer(waiting("Manual testing", "the owner, a check on the phone"), tags: [])

      assert finding.state == :accepting
      assert finding.waiting_for == :person
      assert finding.rule == "board_status"
      assert finding.quote == "the owner, a check on the phone"
      assert finding.since == @status_at
    end

    test "each kind of wait has its own state" do
      for {status, state, waiting_for} <- [
            {"Needs spec", :clarifying, :agent},
            {"Push queue", :verifying, :agent},
            {"Awaiting release", :releasing, :release},
            {"Awaiting deploy", :releasing, :deploy},
            {"In QA", :accepting, :check},
            {"Approval process", :blocked, :external},
            {"Awaiting decision", :waiting_answer, :person},
            {"Account setup", :waiting_answer, :person},
            {"Waiting on issue", :blocked, :issue},
            {"Stale", :stale, :agent}
          ] do
        finding = Rules.infer(waiting(status, "something"), tags: [])
        assert {status, finding.state, finding.waiting_for} == {status, state, waiting_for}
      end
    end

    test "a wait line that names the owner waits for a person" do
      finding =
        Rules.infer(waiting("Deploy hold", "the owner steps and the deploy hold"), tags: [])

      assert finding.waiting_for == :person
    end

    test "a status with no wait line quotes the status" do
      finding =
        Rules.infer(issue(board_status: "In QA", board_status_at: @status_at), tags: [])

      assert finding.state == :accepting
      assert finding.quote == "Board status: In QA"
      assert finding.source_url == "https://example.test/issues/1"
    end

    test "a status that Koba does not know is unknown" do
      assert Rules.infer(issue(board_status: "New column"), tags: []).state == :unknown
    end
  end
end
