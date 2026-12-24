defmodule KobaWeb.TicketsLiveTest do
  use KobaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Koba.Observer
  alias Koba.Tickets.Issue

  setup do
    start_supervised!(Koba.Jido)
    repository = Application.fetch_env!(:koba, :repository)

    issue = fn number, body ->
      %Issue{
        number: number,
        title: "Synthetic #{number}",
        url: "https://example.test/issues/#{number}",
        created_at: ~U[2026-12-14 08:00:00Z],
        board_status: "In Progress",
        comments: [
          %{
            body: body,
            url: "https://example.test/issues/#{number}#c1",
            created_at: ~U[2026-12-15 08:00:00Z]
          }
        ]
      }
    end

    issues = [
      issue.(1, "Mobile 0.7.1 is released. It stays open until the owner confirms on the phone."),
      issue.(2, "Thank you.")
    ]

    :ok =
      Observer.observe(repository, fn _ -> {:ok, %{issues: issues, tags: ["mobile-v0.7.1"]}} end)

    :ok
  end

  test "K1-AC1 the check and its start date are in Waiting for you", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    waiting = view |> element("#waiting-for-you") |> render()

    assert waiting =~ "until the owner confirms on the phone"
    assert waiting =~ "2026-12-15"
    refute waiting =~ "Synthetic 2"
  end

  test "K1-AC2 an unknown ticket is shown as unknown", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert view |> element("#ticket-2") |> render() =~ "unknown"
  end

  test "K1-AC6 a ticket shows the rule, the quote, and the source", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/tickets/1")
    assert html =~ "owner_action"
    assert html =~ "until the owner confirms on the phone"
    assert has_element?(view, ~s(a[href="https://example.test/issues/1#c1"]))
  end

  test "K1-AC7 the page shows the time of the last good read", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert view |> element("#last-good-read") |> render() =~ ~r/\d{4}-\d\d-\d\d \d\d:\d\d/
  end

  test "K2-AC1 a badge shows the state", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#ticket-1 [data-state-badge].rounded-full", "accepting")
  end

  test "K2-AC2 the breadcrumb goes back to the list", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/tickets/1")

    view |> element("nav[aria-label=breadcrumb] a", "Tickets") |> render_click()
    assert_redirect(view, ~p"/")
  end

  test "K2-AC3 an alert shows that a ticket does not exist", %{conn: conn} do
    {:ok, view, _html} = conn |> live(~p"/tickets/999") |> follow_redirect(conn, ~p"/")
    assert has_element?(view, "#flash-error [role=alert][data-part=root]", "Ticket not found")

    # The alert adds left padding to each element after its icon. That padding hid Close.
    refute has_element?(view, "#flash-error [role=alert] > span ~ button")
    view |> element("#flash-error button[aria-label=Close]") |> render_click()
    refute has_element?(view, "#flash-error")
  end
end
