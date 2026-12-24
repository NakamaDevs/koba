defmodule KobaWeb.ManyRepositoriesTest do
  use KobaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Koba.Observer
  alias Koba.Tickets.Issue

  setup do
    start_supervised!(Koba.Jido)

    for name <- ~w(one two three) do
      issue = %Issue{
        number: 1,
        title: "Synthetic #{name}",
        url: "https://example.test/#{name}/1",
        created_at: ~U[2026-12-14 08:00:00Z],
        board_status: "Manual testing"
      }

      quiet = %{issue | number: 2, title: "Quiet #{name}", board_status: "Todo"}
      read = fn _ -> {:ok, %{issues: [issue, quiet], tags: []}} end
      :ok = Observer.observe("example/#{name}", read)
    end

    work = %{"2" => [%{"branch" => "GH-2", "folder" => "wt", "commits" => 0, "changes" => 3}]}

    linear = %{
      "path" => "four",
      "parent" => nil,
      "repository" => "example/four",
      "submodule" => false,
      "meta" => false,
      "worktrees" => 0,
      "last_commit_at" => nil,
      "commits" => %{},
      "linear" => "ABC / Four"
    }

    :ok =
      Koba.Workspace.observe(
        fn ->
          %{
            repositories: [linear],
            tickets: %{"example/two" => %{"work" => work, "on_main" => []}}
          }
        end,
        fn -> {:ok, []} end
      )
  end

  test "K6-AC1 Home shows what is pressing in all repositories", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#waiting-for-you", "Synthetic one")
    assert has_element?(view, "#waiting-for-you", "Synthetic three")
    assert has_element?(view, "#waiting-for-you", "example/two")
    assert has_element?(view, "#in-work", "Quiet two")
    refute has_element?(view, "#in-work", "Quiet one")
    assert has_element?(view, "#home-example-one", "2 open tickets")

    menu =
      view |> element("header nav") |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()

    assert menu =~ ~r/Home\s+Repositories\s+Tickets/
  end

  test "K6-AC2 the filter shows only the selected repositories", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/tickets?#{[repos: "example/one,example/two"]}")
    assert has_element?(view, "#ticket-example-one-1")
    assert has_element?(view, "#ticket-example-two-1")
    refute has_element?(view, "#ticket-example-three-1")

    view |> element("#filter a", "three") |> render_click()
    assert has_element?(view, "#ticket-example-three-1")
    view |> element("#filter a", "one") |> render_click()
    refute has_element?(view, "#ticket-example-one-1")
    view |> element("#filter a", "All") |> render_click()
    assert has_element?(view, "#ticket-example-one-1")
  end

  test "K6-AC4 the same number in two repositories", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/tickets/example/two/2")
    assert html =~ "Quiet two"
    assert html =~ "3 changes"
    {:ok, _view, html} = live(conn, ~p"/tickets/example/one/2")
    assert html =~ "Quiet one"
    refute html =~ "3 changes"
  end

  test "K6-AC5 a repository that uses Linear says so", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/tickets?#{[repos: "example/four"]}")
    assert has_element?(view, "#no-tickets", "ABC / Four")
    assert has_element?(view, "#no-tickets", "Linear")
  end
end
