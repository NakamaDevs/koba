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
        fn -> %{repositories: [repository], tickets: %{}} end,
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

  test "K6-AC3 opens the tickets of one repository or of a selection", %{conn: conn} do
    count = fn name ->
      %{
        "repository" => "Example/#{name}",
        "url" => "https://github.com/Example/#{name}",
        "pushed_at" => "2026-12-21T10:00:00Z",
        "archived" => false,
        "issues" => 2,
        "pulls" => 0,
        "commits" => 0
      }
    end

    root = %{
      "path" => ".",
      "parent" => nil,
      "repository" => "Example/root",
      "submodule" => false,
      "meta" => false,
      "worktrees" => 0,
      "last_commit_at" => nil,
      "commits" => %{}
    }

    :ok =
      Koba.Workspace.observe(
        fn -> %{repositories: [root], tickets: %{}} end,
        fn -> {:ok, Enum.map(~w(root one two), count)} end
      )

    {:ok, view, _html} = live(conn, ~p"/repositories")
    koba = ~p"/tickets?#{[repos: "Example/one"]}"

    assert has_element?(
             view,
             ~s(#github-one a[href="#{koba}"][aria-label="Tickets of one in Koba"])
           )

    assert has_element?(view, ~s(#github-one a[href="https://github.com/Example/one"]))
    refute has_element?(view, "#open-selection")

    view |> element("#github-one input[type=checkbox]") |> render_click()
    view |> element("#github-two input[type=checkbox]") |> render_click()
    both = ~p"/tickets?#{[repos: "Example/one,Example/two"]}"
    assert has_element?(view, ~s(#open-selection[href="#{both}"]), "2")
  end

  test "the page says that the first read is not complete", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/repositories")
    assert has_element?(view, "#first-read")
    :ok = Koba.Workspace.observe(fn -> %{repositories: [], tickets: %{}} end, fn -> {:ok, []} end)
    refute has_element?(view, "#first-read")
  end
end
