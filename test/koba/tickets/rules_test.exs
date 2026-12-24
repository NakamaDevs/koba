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
end
