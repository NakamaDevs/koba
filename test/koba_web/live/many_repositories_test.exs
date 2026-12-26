defmodule KobaWeb.ManyRepositoriesTest do
  use KobaWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest

  alias Koba.Observer
  alias Koba.Tickets.{Issue, Rules, Store}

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
            tickets: %{"example/two" => %{"work" => work, "named" => %{}}}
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
    # A ticket that nobody started does not count as started.
    assert has_element?(view, "#home-example-one", "1 started")
    assert has_element?(view, "#home-example-one", "2 open tickets")

    menu =
      view |> element("header nav") |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()

    assert menu =~ ~r/Home\s+Repositories\s+Tickets\s+Plan\s+Agents\s+Sessions\s+Map/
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

  test "K10-AC1 a ticket shows its pull requests of all repositories", %{conn: conn} do
    pull = %{
      "number" => 5,
      "title" => "Synthetic change",
      "url" => "https://example.test/pull/5",
      "draft" => false,
      "branch" => "fix/GH-1",
      "base" => "dev",
      "updated_at" => DateTime.to_iso8601(DateTime.utc_now()),
      "merged_at" => nil,
      "conflict" => true,
      "review" => nil,
      "checks" => nil,
      "closes" => ["example/two#1"]
    }

    {:ok, view, _html} = live(conn, ~p"/tickets")
    Koba.Pulls.observe(["example/one"], fn _, _ -> {:ok, [pull]} end)

    assert has_element?(view, "#ticket-example-one-1 [data-column=pulls]", "stuck")
    assert has_element?(view, "#ticket-example-two-1 [data-column=pulls]", "one #5")
    refute has_element?(view, "#ticket-example-three-1 [data-column=pulls] a")

    {:ok, view, _html} = live(conn, ~p"/tickets/example/two/1")
    assert has_element?(view, ~s(#pull-requests [data-pull="example/one#5"]), "conflict")
    assert has_element?(view, "#pull-requests", "goes to")
    {:ok, view, _html} = live(conn, ~p"/tickets/example/three/1")
    assert has_element?(view, "#pull-requests", "No open pull request")
  end

  @tag :tmp_dir
  test "K11-AC1 the page shows how far the merged work is", %{conn: conn, tmp_dir: root} do
    path = Path.join(root, "koba.json")

    File.write!(path, """
    {"schema_version": 1, "repositories": [],
     "flow": {"branches": ["integration/*", "dev", "main"], "production_tag": "prod-*"}}
    """)

    :ok = Koba.Workspace.read_config(path)

    pull = fn number, from, to, hours ->
      at = DateTime.utc_now(:second) |> DateTime.add(-hours, :hour) |> DateTime.to_iso8601()

      %{
        "number" => number,
        "title" => "Synthetic change",
        "url" => "https://example.test/pull/#{number}",
        "draft" => false,
        "branch" => from,
        "base" => to,
        "updated_at" => at,
        "merged_at" => at,
        "merge_commit" => "sha#{number}",
        "head" => "head#{number}",
        "fork" => false,
        "conflict" => false,
        "review" => nil,
        "checks" => nil,
        "closes" => []
      }
    end

    first = pull.(5, "fix/GH-2-x", "integration/app-1", 3)
    next = pull.(6, "integration/app-1", "dev", 2)
    Koba.Pulls.observe(["example/one"], fn _, _ -> {:ok, [first, next]} end)

    {:ok, view, _html} = live(conn, ~p"/tickets")
    assert has_element?(view, "#ticket-example-one-2 [data-column=pulls]", "1 merged, on dev")

    {:ok, view, _html} = live(conn, ~p"/tickets/example/one/2")
    row = ~s(#pull-requests [data-pull="example/one#5"])
    assert has_element?(view, row, "integration/app-1")
    assert has_element?(view, row <> " [data-stage]", "on dev")
  end

  @config """
  {"schema_version": 1, "repositories": [
    {"repository": "example/one", "linear_projects": [{"id": "p", "name": "First"}, {"id": "q", "name": "Second"}],
     "related": [{"repository": "example/two", "why": "It calls the API"}]}]}
  """

  @tag :tmp_dir
  test "K7-AC4 K7-AC5 K7-AC6 K27-AC1 the map, an error in the file, and a missing key",
       %{conn: conn, tmp_dir: root} do
    path = Path.join(root, "koba.json")
    File.write!(path, @config)
    :ok = Koba.Workspace.read_config(path)

    {:ok, view, _html} = live(conn, ~p"/map")
    group = "#group-example-one"
    assert has_element?(view, ~s(#{group} [data-node="example/two"]), "2 open tickets")
    assert has_element?(view, "#{group} [data-relation=related]", "It calls the API")
    assert has_element?(view, group, "First, Second")
    refute has_element?(view, "#config-error")

    {:ok, view, _html} = live(conn, ~p"/repositories")
    assert has_element?(view, "#github-one", "2 Linear projects")

    keys = ["LINEAR_API_KEY"]
    old = System.get_env("LINEAR_API_KEY")
    Enum.each(keys, &System.delete_env/1)
    on_exit(fn -> old && System.put_env("LINEAR_API_KEY", old) end)
    {:ok, view, _html} = live(conn, ~p"/tickets")
    assert has_element?(view, "#no-linear-key")

    File.write!(path, "{")
    {:error, _} = Koba.Workspace.read_config(path)

    for page <- [~p"/", ~p"/map", ~p"/repositories", ~p"/tickets"] do
      {:ok, view, _html} = live(conn, page)
      assert has_element?(view, "#config-error", "not valid JSON")
      assert has_element?(view, "#config-error .lucide-circle-exclamation-point")
    end
  end

  test "K7-AC1 a ticket of Linear has its own number", %{conn: conn} do
    issues =
      for n <- 1..160 do
        %Issue{
          number: "APP-#{n}",
          title: "Linear #{n}",
          url: "https://example.test/APP-#{n}",
          created_at: ~U[2026-12-14 08:00:00Z],
          board_status: if(n == 160, do: "In review", else: "Todo")
        }
      end

    # Only the last read: 160 agents would take many seconds.
    dump = &Store.dump(&1, Rules.infer(&1, tags: []))

    :ok =
      Observer.observe("example/five", fn _ -> {:ok, %{issues: [List.last(issues)], tags: []}} end)

    Koba.Repo.update_all(from(r in Observer.Read, where: r.repository == "example/five"),
      set: [tickets: Enum.map(issues, dump)]
    )

    {:ok, view, _html} = live(conn, ~p"/tickets?#{[repos: "example/five"]}")
    assert has_element?(view, "#ticket-example-five-APP-160", "APP-160 Linear 160")
    refute has_element?(view, "#ticket-example-five-APP-159")
    view |> element("#more-tickets a", "Show all 160") |> render_click()
    assert has_element?(view, "#ticket-example-five-APP-159")

    {:ok, _view, html} = live(conn, ~p"/tickets/example/five/APP-160")
    assert html =~ "APP-160 Linear 160"
  end

  test "K6-AC5 a repository that uses Linear says so", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/tickets?#{[repos: "example/four"]}")
    assert has_element?(view, "#no-tickets", "ABC / Four")
    assert has_element?(view, "#no-tickets", "Linear")
  end
end
