defmodule KobaWeb.RepositoriesLiveTest do
  use KobaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "K3-AC3 shows the counts of a repository and the totals", %{conn: conn} do
    repository = %{
      "path" => "app",
      "parent" => nil,
      "repository" => "Example/app",
      "submodule" => false,
      "meta" => true,
      "worktrees" => 3,
      "last_commit_at" => "2026-12-20T10:00:00Z",
      "commits" => %{Date.to_iso8601(Date.utc_today()) => 4}
    }

    counts = %{
      "repository" => "Example/app",
      "url" => "https://github.com/Example/app",
      "pushed_at" => "2026-12-21T10:00:00Z",
      "archived" => false,
      "issues" => 32,
      "pulls" => 5,
      "commits" => 0
    }

    :ok =
      Koba.Workspace.observe(
        fn -> %{repositories: [repository], work: %{}, on_main: []} end,
        fn -> {:ok, [counts]} end
      )

    {:ok, view, _html} = live(conn, ~p"/repositories")
    assert has_element?(view, "#repository-app [data-column=issues]", "32")
    assert has_element?(view, "#repository-app [data-column=pulls]", "5")
    assert has_element?(view, "#repository-app [data-column=worktrees]", "3")
    assert has_element?(view, "#repository-app [data-column=commits]", "4")
    assert has_element?(view, "#total-issues", "32")
    assert has_element?(view, "header a", "Tickets")
  end
end
