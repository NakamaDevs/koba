defmodule Koba.Tickets.TicketAgentTest do
  # Not async: the agent processes write through a shared sandbox connection.
  use Koba.DataCase, async: false

  alias Koba.Tickets.{Finding, Issue, Store}

  @since ~U[2026-12-15 11:12:00Z]

  defp finding do
    %Finding{
      state: :accepting,
      rule: "person",
      quote: "The owner confirms on the phone.",
      source_url: "https://example.test/issues/1#c1",
      since: @since,
      waiting_for: :person
    }
  end

  defp issue(number) do
    %Issue{
      number: number,
      title: "Synthetic",
      url: "https://example.test/#{number}",
      created_at: @since
    }
  end

  defp start_instance do
    start_supervised!(Koba.Jido, id: :koba_jido_under_test)
  end

  test "a second observation replaces the first" do
    start_instance()
    assert :ok = Store.observe("example/repo", issue(2), finding())

    assert :ok =
             Store.observe("example/repo", issue(2), %{
               finding()
               | state: :releasing,
                 rule: "release"
             })

    assert {:ok, %{finding: %{state: :releasing, rule: "release"}}} =
             Store.fetch("example/repo", 2)
  end

  test "a ticket that was never observed is not found" do
    start_instance()
    assert {:error, :not_found} = Store.fetch("example/repo", 404)
  end
end
