defmodule KobaWeb.PlanLiveTest do
  use KobaWeb.ConnCase, async: false

  import Koba.AgentFixture
  import Phoenix.LiveViewTest

  alias Koba.{Observer, Planner, Repo, Workspace}
  alias Koba.Planner.{Item, Plan}
  alias Koba.Tickets.Issue

  setup %{conn: conn} do
    start_supervised!(Koba.Jido)
    root = agents!()
    Planner.subscribe()

    answer = %{
      type: "result",
      total_cost_usd: 0.1,
      structured_output: %{
        summary: "One item is ready.",
        items: [%{title: "Add a search", spec: "## Goal", plan: "## Plan"}]
      }
    }

    File.write!(Path.join(root, "plan.json"), Jason.encode!(answer) <> "\n")
    %{conn: %{conn | host: "localhost"}, root: root}
  end

  test "K25-AC1 the menu opens the page with the form", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/agents")

    {:ok, view, _} =
      view |> element("header nav a", "Plan") |> render_click() |> follow_redirect(conn, "/plan")

    assert has_element?(view, "#plan-form")
    # One repository needs no selection, but the form says its name.
    refute has_element?(view, "#plan-form select")
    assert has_element?(view, "#plan-form", "example/repo")
  end

  test "K25-AC2 the owner selects one of the repositories", %{conn: conn, root: root} do
    two!(root)
    {:ok, view, _} = live(conn, ~p"/plan")

    for name <- ["example/other", "example/repo"],
        do: assert(has_element?(view, "#plan-form option[value='#{name}']"))

    refute has_element?(view, "#plan-form option[selected]")
    assert has_element?(view, "#plan-form option:first-child[value='']", "Select a repository")

    view
    |> form("#plan-form", text: "I want a search", repository: "example/other")
    |> render_submit()

    wait(fn -> match?([%{state: "ready"}], Planner.plans(["example/other"])) end)
    assert has_element?(view, "[data-plan-state=ready]", "example/other")
    assert has_element?(view, "[data-item-state=draft] input[value='Add a search']")
  end

  test "K25-AC3 without a repository, Koba starts no plan and keeps the text", %{
    conn: conn,
    root: root
  } do
    two!(root)
    {:ok, view, _} = live(conn, ~p"/plan")

    assert view |> form("#plan-form", text: "I want a search") |> render_submit() =~
             "Select the repository first"

    assert has_element?(view, "#plan-prompt", "I want a search")

    # Only a repository that the page offers.
    render_hook(view, "plan-start", %{"text" => "Do it", "repository" => "example/unknown"})
    render_hook(view, "plan-start", %{"text" => "Do it"})
    assert Planner.plans([]) == []

    {:ok, view, _} = live(conn, ~p"/plan?repos=example/repo")
    render_hook(view, "plan-start", %{"text" => "Do it", "repository" => "example/other"})
    assert Planner.plans([]) == []
  end

  test "K25-AC3 an error of a file keeps the text and the repository", %{conn: conn, root: root} do
    two!(root)
    instructions!(root, %{".koba/spec.md" => String.duplicate("a", 4_001)})
    {:ok, view, _} = live(conn, ~p"/plan")

    assert view
           |> form("#plan-form", text: "I want a search", repository: "example/repo")
           |> render_submit() =~ ".koba/spec.md is too long"

    assert has_element?(view, "#plan-prompt", "I want a search")
    assert has_element?(view, "#plan-form option[value='example/repo'][selected]")
  end

  test "K25-AC4 the plans of all repositories, or of the selection", %{conn: conn, root: root} do
    two!(root)
    one = plan!("example/repo")
    two = plan!("example/other")

    {:ok, view, _} = live(conn, ~p"/plan")
    assert has_element?(view, "#plan-#{one.id}", "example/repo")
    assert has_element?(view, "#plan-#{two.id}", "example/other")
    refute has_element?(view, "#all-repositories")

    {:ok, view, _} = live(conn, ~p"/plan?repos=Example/Repo")
    assert has_element?(view, "#plan-#{one.id}")
    refute has_element?(view, "#plan-#{two.id}")
    assert has_element?(view, "#plan-form input[name=repository][value='example/repo']")

    view |> element("#all-repositories") |> render_click()
    assert has_element?(view, "#plan-#{two.id}")
  end

  test "K25-AC4 the page has the last 20 plans, and a selection has 5", %{conn: conn} do
    plans = for _ <- 1..21, do: plan!("example/repo")
    {:ok, view, _} = live(conn, ~p"/plan")
    refute has_element?(view, "#plan-#{hd(plans).id}")
    assert has_element?(view, "#plan-#{Enum.at(plans, 1).id}")
    {:ok, view, _} = live(conn, ~p"/plan?repos=example/repo")
    refute has_element?(view, "#plan-#{Enum.at(plans, 15).id}")
    assert has_element?(view, "#plan-#{Enum.at(plans, 16).id}")
  end

  test "K25-AC5 the Tickets page has only a link, which keeps the selection", %{
    conn: conn,
    root: root
  } do
    two!(root)
    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    refute has_element?(view, "#planner")
    refute has_element?(view, "#plan-form")

    {:ok, view, _} =
      view
      |> element("#plan-link", "Plan new work")
      |> render_click()
      |> follow_redirect(conn, ~p"/plan?#{[repos: "example/repo"]}")

    assert has_element?(view, "#plan-form input[name=repository][value='example/repo']")

    {:ok, view, _} = live(conn, ~p"/tickets")
    assert has_element?(view, "#plan-link[href='/plan']")
  end

  test "K25-AC6 an agent starts from a ticket of a plan", %{conn: conn} do
    plan = plan!("example/repo")

    Repo.insert!(%Item{
      plan_id: plan.id,
      position: 1,
      title: "Add a search",
      spec: "",
      plan_text: "",
      state: "todo",
      number: "7",
      url: "https://g.test/7"
    })

    {:ok, view, _} = live(conn, ~p"/plan")
    refute has_element?(view, "[data-item-state=todo] [phx-click=work-open]")

    # The page gets the ticket after Koba read the tracker.
    issue = %Issue{
      number: 7,
      title: "Add a search",
      url: "https://g.test/7",
      created_at: ~U[2026-12-14 08:00:00Z]
    }

    :ok = Observer.observe("example/repo", fn _ -> {:ok, %{issues: [issue], tags: []}} end)
    view |> element("[data-item-state=todo] [phx-click=work-open]") |> render_click()
    assert has_element?(view, "[phx-submit=work-start]")
  end

  test "K25-AC7 a visitor that Koba does not know can only read", %{conn: conn, root: root} do
    two!(root)
    plan = plan!("example/repo")
    {:ok, view, _} = live(%{conn | host: "100.64.0.1"}, ~p"/plan")
    assert has_element?(view, "#plan-#{plan.id}")
    refute has_element?(view, "#plan-form")
    render_hook(view, "plan-start", %{"text" => "Do it", "repository" => "example/repo"})
    render_hook(view, "plan-close", %{"id" => plan.id})
    assert [%{id: id}] = Planner.plans([])
    assert id == plan.id
  end

  test "K25-AC8 without a clone, the page has no form", %{conn: conn, root: root} do
    plan = plan!("example/repo")
    config!(root, [%{"repository" => "example/repo", "path" => "gone"}])
    {:ok, view, _} = live(conn, ~p"/plan")
    assert has_element?(view, "#no-clones", "Koba found no clone")
    refute has_element?(view, "#plan-form")
    assert has_element?(view, "#plan-#{plan.id}")
  end

  test "K25-AC8 the page names a selected repository without a clone", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/plan?repos=example/repo,example/gone")
    assert has_element?(view, "#no-clones", "example/gone")
    refute has_element?(view, "#no-clones", "example/repo")
    assert has_element?(view, "#plan-form input[name=repository][value='example/repo']")
  end

  test "K25-AC2 the repositories come from koba.json and from the folders", %{root: root} do
    File.mkdir_p!(Path.join(root, "workspace/found"))

    config!(root, [
      %{"repository" => "example/Repo", "path" => "repo"},
      %{"repository" => "example/moved"},
      %{"repository" => "example/gone", "path" => "gone"}
    ])

    found =
      for {name, path} <- [
            {"example/repo", "old"},
            {"example/moved", "found"},
            {"example/B", "found"},
            {"example/deleted", "deleted"},
            {nil, "found"}
          ],
          do: %{
            "repository" => name,
            "path" => path,
            "parent" => nil,
            "submodule" => false,
            "meta" => false,
            "worktrees" => 0,
            "last_commit_at" => nil,
            "commits" => %{},
            "linear" => nil
          }

    :ok =
      Workspace.observe(fn -> %{repositories: found, tickets: %{}} end, fn -> {:ok, []} end)

    assert Planner.repositories() == ["example/B", "example/moved", "example/Repo"]
  end

  defp two!(root) do
    File.mkdir_p!(Path.join(root, "workspace/other"))
    source = Path.join(root, "source")
    Koba.GitFixture.git!(root, ["clone", "-q", source, Path.join(root, "workspace/other")])

    config!(root, [
      %{"repository" => "example/repo", "path" => "repo"},
      %{"repository" => "example/other", "path" => "other"}
    ])
  end

  defp config!(root, entries) do
    file = Path.join(root, "koba.json")
    File.write!(file, Jason.encode!(%{"schema_version" => 1, "repositories" => entries}))
    :ok = Workspace.read_config(file)
  end

  defp plan!(repository) do
    Repo.insert!(%Plan{
      repository: repository,
      prompt: "An idea for #{repository}",
      state: "ready",
      created_at: DateTime.utc_now(:second)
    })
  end

  defp wait(condition) do
    unless condition.() do
      receive do
        :plans_changed -> wait(condition)
      after
        5_000 -> flunk("No change: #{inspect(Planner.plans([]))}")
      end
    end
  end
end
