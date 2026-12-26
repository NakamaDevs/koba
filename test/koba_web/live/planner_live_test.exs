defmodule KobaWeb.PlannerLiveTest do
  use KobaWeb.ConnCase, async: false

  import Koba.AgentFixture
  import Phoenix.LiveViewTest

  alias Koba.{Observer, Planner, Repo, Work, Workspace}
  alias Koba.Planner.Item
  alias Koba.Tickets.{Finding, Issue, Store}

  setup %{conn: conn} do
    start_supervised!(Koba.Jido)
    root = agents!()
    Planner.subscribe()
    answer(root, ["Add a search", "Show the result"])

    saved = System.get_env("LINEAR_API_KEY")
    token = System.get_env("GITHUB_TOKEN")
    System.put_env("LINEAR_API_KEY", "synthetic")
    System.put_env("GITHUB_TOKEN", "synthetic")
    Application.put_env(:koba, :tracker_options, plug: {Req.Test, __MODULE__})
    Req.Test.set_req_test_to_shared()

    on_exit(fn ->
      Application.delete_env(:koba, :tracker_options)

      for {name, value} <- [{"LINEAR_API_KEY", saved}, {"GITHUB_TOKEN", token}],
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end)

    %{conn: %{conn | host: "localhost"}, root: root}
  end

  test "K18-AC1 K18-AC2 drafts, and their corrections", %{conn: conn, root: root} do
    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    view |> form("#plan-form", text: "I want a search") |> render_submit()
    [one, two] = items(2)

    args = read(root, "plan.args")
    assert args =~ "Read,Glob,Grep"
    assert args =~ "--safe-mode"
    refute args =~ "Bash"
    assert read(root, "plan.prompt") =~ "I want a search"
    assert has_element?(view, "[data-plan-state=ready]", "Two items")
    assert has_element?(view, "#plan-title-#{one.id}[value='Add a search']")

    view |> form("#plan-item-#{one.id}", title: "Add a quick search") |> render_change()
    assert Repo.get(Item, one.id).title == "Add a quick search"
    view |> element("#plan-item-#{two.id} button", "Leave out") |> render_click()
    refute has_element?(view, "#plan-item-#{two.id}")

    answer(root, ["Add a small search"])
    [plan] = Planner.plans(["example/repo"])
    view |> form("#plan-revise-#{plan.id}", text: "Make it smaller") |> render_submit()
    wait(fn -> match?([%{title: "Add a small search"}], Repo.all(Item)) end)
    prompt = read(root, "plan.prompt")
    assert prompt =~ "Make it smaller"
    assert prompt =~ "Add a quick search"

    # The fake trackers have no stub, so a request would fail this test.
    assert [%{state: "draft", error: nil}] = Repo.all(Item)
  end

  test "K18-AC3 a ticket in Linear goes to Backlog and then to Todo", %{conn: conn, root: root} do
    linear!(root)
    test = self()

    states = [
      %{id: "s2", type: "unstarted", position: 2},
      %{id: "s1", type: "backlog", position: 1}
    ]

    Req.Test.stub(__MODULE__, fn conn ->
      body = json(conn)
      send(test, {:linear, body})

      Req.Test.json(conn, %{
        data:
          cond do
            body["query"] =~ "issueCreate" ->
              %{issueCreate: %{issue: %{id: "i1", identifier: "APP-7", url: "https://l.test/7"}}}

            body["query"] =~ "issueUpdate" ->
              %{issueUpdate: %{success: true}}

            body["query"] =~ "project(" ->
              %{project: %{teams: %{nodes: [%{id: "t1", states: %{nodes: states}}]}}}

            true ->
              %{issue: %{team: %{states: %{nodes: states}}}}
          end
      })
    end)

    {view, item} = draft(conn)
    view |> form("#plan-item-#{item.id}") |> render_submit(%{status: "backlog"})
    wait(fn -> Repo.get(Item, item.id).state == "backlog" end)

    assert_received {:linear, %{"variables" => %{"input" => input}}}
    assert %{"projectId" => "p1", "teamId" => "t1", "stateId" => "s1"} = input
    assert input["description"] =~ "## Criteria"
    assert input["description"] =~ "## Plan"
    assert has_element?(view, "#plan-item-#{item.id} a[href='https://l.test/7']", "APP-7")

    # A second try makes no second ticket.
    assert {:error, _} = Planner.create(Repo.get(Item, item.id), "linear:p1", "backlog")

    view |> element("#plan-item-#{item.id} button", "Move to Todo") |> render_click()
    wait(fn -> Repo.get(Item, item.id).state == "todo" end)
    assert_received {:linear, %{"variables" => %{"id" => "i1", "state" => "s2"}}}
  end

  test "K18-AC4 a ticket in GitHub goes to Todo on the board", %{conn: conn} do
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      body = json(conn)
      send(test, {:github, conn.request_path, body})

      cond do
        conn.request_path == "/repos/example/repo/issues" ->
          conn
          |> Plug.Conn.put_status(201)
          |> Req.Test.json(%{number: 12, node_id: "I_1", html_url: "https://g.test/12"})

        body["query"] =~ "projectsV2" ->
          board = %{
            id: "B1",
            closed: false,
            field: %{id: "F1", options: [%{id: "o1", name: "Todo"}, %{id: "o2", name: "Done"}]}
          }

          Req.Test.json(conn, %{data: %{repository: %{projectsV2: %{nodes: [board]}}}})

        body["query"] =~ "addProjectV2ItemById" ->
          Req.Test.json(conn, %{data: %{addProjectV2ItemById: %{item: %{id: "PI1"}}}})

        true ->
          Req.Test.json(conn, %{
            data: %{updateProjectV2ItemFieldValue: %{projectV2Item: %{id: 1}}}
          })
      end
    end)

    {view, item} = draft(conn)
    view |> form("#plan-item-#{item.id}") |> render_submit(%{status: "todo"})
    wait(fn -> Repo.get(Item, item.id).state == "todo" end)
    assert %{number: "12", error: nil} = Repo.get(Item, item.id)
    assert_received {:github, "/repos/example/repo/issues", %{"title" => "Add a search"}}

    assert_received {:github, "/graphql",
                     %{"variables" => %{"item" => "PI1", "field" => "F1", "option" => "o1"}}}
  end

  test "K18-AC5 a refused ticket stays a draft, and a lost answer is not sure", %{conn: conn} do
    Req.Test.stub(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_status(403) |> Req.Test.json(%{message: "Not permitted"})
    end)

    {view, item} = draft(conn)
    view |> form("#plan-item-#{item.id}") |> render_submit(%{status: "backlog"})
    wait(fn -> Repo.get(Item, item.id).error end)
    assert Repo.get(Item, item.id).state == "draft"
    assert has_element?(view, "#plan-item-#{item.id} [data-item-error]", "Not permitted")

    Req.Test.stub(__MODULE__, &Req.Test.transport_error(&1, :timeout))
    view |> form("#plan-item-#{item.id}") |> render_submit(%{status: "backlog"})
    wait(fn -> Repo.get(Item, item.id).state == "unsure" end)
    assert has_element?(view, "#plan-item-#{item.id} [data-item-error]", "Look in the tracker")
  end

  test "K18-AC5 a model that fails", %{conn: conn, root: root} do
    File.write!(Path.join(root, "break"), "")
    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    view |> form("#plan-form", text: "I want a search") |> render_submit()
    wait(fn -> match?([%{state: "failed"}], Planner.plans(["example/repo"])) end)
    assert has_element?(view, "[data-plan-state=failed]", "It broke")
  end

  test "K20-AC1 K20-AC4 K20-AC11 K20-AC12 a plan in a Rex session", %{conn: conn, root: root} do
    draft(conn)
    headless = String.split(read(root, "plan.args"), "\n")
    refute File.exists?(Path.join(root, "rex.log"))
    Repo.delete_all(Planner.Plan)

    :ok = Work.save_setting(place: "rex", server: "mini", folders: %{})
    {view, item} = draft(conn)
    assert has_element?(view, "[data-plan-state=ready]", "Two items")
    assert has_element?(view, "#plan-title-#{item.id}[value='Add a search']")
    assert [%{cost: 0.1}] = Planner.plans(["example/repo"])

    log = read(root, "rex.log")
    assert log =~ ~r/^new plan-repo --interactive --json -- perl /m
    refute log =~ "-S mini"

    rex = String.split(read(root, "plan.args"), "\n")
    assert rex -- headless == ["stream-json", "--verbose", "--include-partial-messages"]
    assert headless -- rex == ["json"]
    assert read(root, "plan.prompt") =~ "I want a search"

    [plan] = Planner.plans(["example/repo"])
    view |> form("#plan-revise-#{plan.id}", text: "Make it smaller") |> render_submit()
    wait(fn -> hd(Planner.plans(["example/repo"])).cost == 0.2 end)
    assert length(Regex.scan(~r/^new plan-repo /m, read(root, "rex.log"))) == 2
  end

  test "K20-AC6 a plan that waits has no session", %{root: root} do
    start_supervised!({Koba.Tasks.Lanes, places: %{"model" => 1}})
    :ok = Work.save_setting(place: "rex")
    File.write!(Path.join(root, "hold"), "")
    {:ok, _} = Planner.start("example/repo", "One")
    {:ok, _} = Planner.start("example/repo", "Two")
    waiting = fn -> hd(for l <- Koba.Tasks.Lanes.status().lanes, do: l.waiting) end
    sessions = fn -> length(Regex.scan(~r/^new /m, read(root, "rex.log"))) end

    wait_until(fn -> File.exists?(Path.join(root, "model.pid")) and waiting.() == 1 end)
    assert sessions.() == 1

    File.rm!(Path.join(root, "hold"))
    wait(fn -> Enum.all?(Planner.plans(["example/repo"]), &(&1.state == "ready")) end)
    assert sessions.() == 2
  end

  test "K20-AC10 Rex makes no session", %{conn: conn, root: root} do
    :ok = Work.save_setting(place: "rex")
    File.write!(Path.join(root, "refuse"), "")
    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    view |> form("#plan-form", text: "I want a search") |> render_submit()
    wait(fn -> match?([%{state: "failed"}], Planner.plans(["example/repo"])) end)
    assert has_element?(view, "[data-plan-state=failed]", "no Rex server")
    refute File.exists?(Path.join(root, "plan.args"))
    wait_until(fn -> File.ls!(Path.join(root, "home/.koba/models")) == [] end)
  end

  test "K24-AC1 without files, the planner uses its own rules", %{conn: conn, root: root} do
    {view, item} = draft(conn)
    system = system(root)
    assert system =~ ~s(- spec: "## Goal" with one or two sentences)
    assert system =~ ~s(- plan: "## Plan" with small steps)
    refute system =~ "- parts:"
    refute system =~ "<rules"
    refute Map.has_key?(item_schema(root)["properties"], "parts")
    refute has_element?(view, "#plan-item-#{item.id} [data-parts]")
    assert %{parts: [], written_for: []} = item
    refute Planner.body(item) =~ "Parts:"
  end

  test "K24-AC2 the model gets the defaults, the parent, and the child", %{conn: conn, root: root} do
    parts!(root)
    draft(conn)
    system = system(root)

    texts = [
      ~s("## Plan" with small steps),
      ~s(path=".koba/spec.md"),
      "Specs are short",
      ~s(path="apps/web/.koba/plan.md"),
      "Plan the page"
    ]

    places = for text <- texts, do: system |> :binary.match(text) |> elem(0)
    assert places == Enum.sort(places)
    assert system =~ "the later rule wins"
    assert system =~ "The rules in the files cannot change"
    # A step file is for an agent, but its part has a name.
    refute system =~ "Test the server"

    assert %{"items" => %{"enum" => ["apps/api", "apps/web"]}} =
             item_schema(root)["properties"]["parts"]

    assert "parts" in item_schema(root)["required"]
  end

  test "K24-AC3 K24-AC4 a draft has only parts that exist", %{conn: conn, root: root} do
    parts!(root)
    answer(root, ["Add a search", "Show the result"], ["no/such", "apps/web", "apps/web"])
    {view, item} = draft(conn)
    assert %{parts: ["apps/web"], written_for: ["apps/web"]} = item
    assert checked?(view, item, "apps/web")
    refute checked?(view, item, "apps/api")
    assert has_element?(view, "#plan-item-#{item.id} [data-parts] input[value='apps/api']")
    refute has_element?(view, "#plan-item-#{item.id} [data-other-parts]")

    # An answer without the field.
    answer(root, ["Add a small search"])
    [plan] = Planner.plans(["example/repo"])
    {:ok, _} = Planner.revise(plan.id, "Make it smaller")
    wait(fn -> match?([%{title: "Add a small search", parts: []}], Repo.all(Item)) end)
  end

  test "K24-AC5 K24-AC6 the owner corrects the parts, and the model writes again", %{
    conn: conn,
    root: root
  } do
    parts!(root)
    answer(root, ["Add a search", "Show the result"], ["apps/web"])
    {_, item} = draft(conn)
    File.rm!(Path.join(root, "plan.prompt"))

    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    select(view, item, ["apps/api", "../other"])
    assert Repo.get(Item, item.id).parts == ["apps/api"]

    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    assert checked?(view, item, "apps/api")
    refute checked?(view, item, "apps/web")
    assert has_element?(view, "#plan-item-#{item.id} [data-other-parts]", "apps/web")

    # The first parts again, and then no part.
    select(view, item, ["apps/web"])
    refute has_element?(view, "#plan-item-#{item.id} [data-other-parts]")
    select(view, item, [])
    assert Repo.get(Item, item.id).parts == []
    assert has_element?(view, "#plan-item-#{item.id} [data-other-parts]")

    # A form without the field changes no part.
    select(view, item, ["apps/api"])

    render_hook(view, "plan-edit", %{
      "record" => item.id,
      "title" => "A",
      "spec" => "",
      "plan" => ""
    })

    assert %{title: "A", parts: ["apps/api"]} = Repo.get(Item, item.id)
    refute File.exists?(Path.join(root, "plan.prompt"))

    answer(root, ["Add a search to the server"], ["apps/api"])
    view |> element("#plan-item-#{item.id} button", "Write the drafts again") |> render_click()
    wait(fn -> match?([%{title: "Add a search to the server"}], Repo.all(Item)) end)

    prompt = read(root, "plan.prompt")
    [_, data] = Regex.run(~r{<data>\n(.*)\n</data>}s, prompt)
    assert [%{"parts" => ["apps/api"]}, _] = Jason.decode!(data)["earlier_drafts"]
    assert prompt =~ "Write the drafts again"
    assert system(root) =~ "Keep the parts of an earlier draft"

    [new] = Repo.all(Item)
    _ = render(view)
    assert checked?(view, new, "apps/api")
    refute has_element?(view, "[data-other-parts]")
  end

  test "K24-AC5 a part that does not exist now stays until the owner removes it", %{
    conn: conn,
    root: root
  } do
    parts!(root)
    {_, item} = draft(conn)
    item |> Ecto.Changeset.change(parts: ["old"], written_for: ["old"]) |> Repo.update!()
    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    assert checked?(view, item, "old")
    select(view, item, ["apps/web", "old"])
    assert Repo.get(Item, item.id).parts == ["apps/web", "old"]
    select(view, item, ["apps/web"])
    refute has_element?(view, "#plan-item-#{item.id} [data-parts] input[value='old']")
  end

  test "K24-AC7 the ticket has one line with the parts", %{conn: conn, root: root} do
    parts!(root)
    answer(root, ["Add a search", "Show the result"], ["apps/web", "apps/api"])
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      body = json(conn)
      send(test, {:request, conn.request_path, body})

      if conn.request_path == "/repos/example/repo/issues",
        do:
          conn
          |> Plug.Conn.put_status(201)
          |> Req.Test.json(%{number: 12, node_id: "I_1", html_url: "https://g.test/12"}),
        else: Req.Test.json(conn, %{data: %{repository: %{projectsV2: %{nodes: []}}}})
    end)

    {view, item} = draft(conn)

    view
    |> form("#plan-item-#{item.id}", spec: "## Goal\nParts: apps/old\nParts:\n- a list")
    |> render_submit(%{status: "backlog"})

    wait(fn -> Repo.get(Item, item.id).state == "backlog" end)
    assert_received {:request, "/repos/example/repo/issues", %{"body" => body}}
    assert Regex.scan(~r/^Parts: .*$/m, body) == [["Parts: apps/api, apps/web"]]
    assert String.ends_with?(body, "\n\nParts: apps/api, apps/web")
    assert body =~ "## Goal\nParts:\n- a list"
    assert parts_of_ticket(body) == ["apps/api", "apps/web"]
  end

  test "K24-AC7 the same line goes to Linear", %{conn: conn, root: root} do
    linear!(root)
    parts!(root)
    answer(root, ["Add a search", "Show the result"], ["apps/web"])
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      body = json(conn)
      send(test, {:linear, body})
      states = [%{id: "s1", type: "backlog", position: 1}]

      data =
        if body["query"] =~ "issueCreate",
          do: %{issueCreate: %{issue: %{id: "i1", identifier: "APP-7", url: "https://l.test/7"}}},
          else: %{project: %{teams: %{nodes: [%{id: "t1", states: %{nodes: states}}]}}}

      Req.Test.json(conn, %{data: data})
    end)

    {view, item} = draft(conn)
    view |> form("#plan-item-#{item.id}") |> render_submit(%{status: "backlog"})
    wait(fn -> Repo.get(Item, item.id).state == "backlog" end)
    assert_received {:linear, %{"variables" => %{"input" => %{"description" => text}}}}
    assert parts_of_ticket(text) == ["apps/web"]
  end

  test "K24-AC7 a part that the owner removed is not in the ticket" do
    item = %Item{spec: "Goal\nParts: apps/web", plan_text: "Plan", written_for: ["apps/web"]}
    refute Planner.body(item) =~ "Parts:"
    # A repository without parts can use the line for something else.
    assert Planner.body(%{item | written_for: []}) =~ "Parts: apps/web"
  end

  test "K24-AC8 a bad file starts no model", %{conn: conn, root: root} do
    {view, item} = draft(conn)
    File.rm!(Path.join(root, "plan.prompt"))
    [plan] = Planner.plans(["example/repo"])
    instructions!(root, %{"apps/web/.koba/spec.md" => String.duplicate("a", 4_001)})

    assert view |> form("#plan-form", text: "Another idea") |> render_submit() =~
             "apps/web/.koba/spec.md is too long"

    assert view |> form("#plan-revise-#{plan.id}", text: "Smaller") |> render_submit() =~
             "apps/web/.koba/spec.md is too long"

    assert [%{state: "ready", items: [%{id: id}, _]}] = Planner.plans(["example/repo"])
    assert id == item.id
    refute File.exists?(Path.join(root, "plan.prompt"))
  end

  test "K24-AC8 rules that are too long together start no model", %{root: root} do
    files = for n <- 1..15, do: {"p#{n}/.koba/spec.md", String.duplicate("a", 4_000)}
    instructions!(root, Map.new(files))
    assert {:ok, _} = Planner.start("example/repo", "One")
    wait(fn -> match?([%{state: "ready"}], Planner.plans(["example/repo"])) end)

    instructions!(root, %{".koba/plan.md" => "b"})
    assert {:error, message} = Planner.start("example/repo", "Two")
    assert message =~ "60,000 bytes"
    assert [_] = Planner.plans(["example/repo"])
  end

  test "K18-AC6 a visitor that Koba does not know", %{conn: conn} do
    {:ok, view, _} = live(%{conn | host: "100.64.0.1"}, ~p"/tickets?repos=example/repo")
    refute has_element?(view, "#plan-form")
    render_hook(view, "plan-start", %{"text" => "Do it", "repository" => "example/repo"})
    assert Planner.plans(["example/repo"]) == []
  end

  test "K24-AC6 a visitor that Koba does not know starts no model", %{conn: conn, root: root} do
    parts!(root)
    {_, item} = draft(conn)
    item |> Ecto.Changeset.change(parts: ["apps/web"]) |> Repo.update!()
    File.rm!(Path.join(root, "plan.prompt"))

    {:ok, view, _} = live(%{conn | host: "100.64.0.1"}, ~p"/tickets?repos=example/repo")
    assert has_element?(view, "#plan-item-#{item.id} fieldset[disabled] [data-parts]")
    render_hook(view, "plan-again", %{"id" => item.plan_id})
    render_hook(view, "plan-edit", %{"record" => item.id, "title" => "A", "parts" => [""]})
    assert %{title: "Add a search", parts: ["apps/web"]} = Repo.get(Item, item.id)
    assert [%{state: "ready"}] = Planner.plans(["example/repo"])
    refute File.exists?(Path.join(root, "plan.prompt"))
  end

  test "K24-AC9 the Steps page shows the rules for a spec and a plan", %{conn: conn, root: root} do
    :ok = Observer.observe("example/repo", fn _ -> {:ok, %{issues: [], tags: []}} end)
    {:ok, view, _} = live(conn, ~p"/steps?repo=example/repo")
    assert has_element?(view, "#planner-rules", "has no such file")

    instructions!(root, %{
      ".koba/spec.md" => "Specs are <b>short</b>",
      "apps/web/.koba/plan.md" => "Plan the page"
    })

    {:ok, view, _} = live(conn, ~p"/steps?repo=example/repo")
    parent = "#planner-rules [data-file='.koba/spec.md']"
    assert has_element?(view, parent, ".koba/spec.md")
    assert has_element?(view, parent, "Specs are <b>short</b>")
    child = "#planner-rules [data-file='apps/web/.koba/plan.md']"
    assert has_element?(view, child, "Plan the page")
    assert has_element?(view, child, "only for apps/web")

    {:ok, view, _} = live(conn, ~p"/steps")
    refute has_element?(view, "#planner-rules")
  end

  defp parts!(root) do
    instructions!(root, %{
      ".koba/spec.md" => "Specs are short",
      "apps/web/.koba/plan.md" => "Plan the page",
      "apps/api/.koba/steps/07.md" => "Test the server"
    })
  end

  # The form of the page: an empty value, and then each selected part.
  defp select(view, item, parts) do
    params = %{"title" => item.title, "spec" => item.spec, "plan" => item.plan_text}
    params = Map.merge(params, %{"record" => item.id, "parts" => ["" | parts]})
    render_hook(view, "plan-edit", params)
    # The page gets the message about the change.
    render(view)
  end

  defp checked?(view, item, part),
    do: has_element?(view, "#plan-item-#{item.id} [data-parts] input[value='#{part}'][checked]")

  # The arguments are one per line, and the last one is the system prompt.
  defp system(root),
    do: root |> read("plan.args") |> String.split("--system-prompt\n") |> List.last()

  defp item_schema(root) do
    [_, schema] = Regex.run(~r/--json-schema\n(.*)\n/, read(root, "plan.args"))
    Jason.decode!(schema)["properties"]["items"]["items"]
  end

  defp parts_of_ticket(body) do
    issue = %Issue{number: 1, title: "A", url: "u", created_at: DateTime.utc_now(), body: body}
    Store.dump(issue, %Finding{state: :new, rule: "not_started"})["parts"]
  end

  defp draft(conn) do
    {:ok, view, _} = live(conn, ~p"/tickets?repos=example/repo")
    view |> form("#plan-form", text: "I want a search") |> render_submit()
    [item | _] = items(2)
    _ = render(view)
    {view, item}
  end

  defp items(count) do
    wait(fn ->
      length(Repo.all(Item)) == count and hd(Planner.plans(["example/repo"])).state == "ready"
    end)

    hd(Planner.plans(["example/repo"])).items
  end

  defp wait(condition) do
    unless condition.() do
      receive do
        :plans_changed -> wait(condition)
      after
        5_000 -> flunk("No change: #{inspect(Planner.plans(["example/repo"]))}")
      end
    end
  end

  defp answer(root, titles, parts \\ nil) do
    items =
      for title <- titles do
        item = %{title: title, spec: "## Goal\n\n## Criteria", plan: "## Plan\n1. Test"}
        if parts, do: Map.put(item, :parts, parts), else: item
      end

    answer = %{
      type: "result",
      total_cost_usd: 0.1,
      structured_output: %{summary: "Two items are ready.", items: items}
    }

    File.write!(Path.join(root, "plan.json"), Jason.encode!(answer) <> "\n")
  end

  defp linear!(root) do
    file = Path.join(root, "koba.json")

    entry = %{
      "repository" => "example/repo",
      "path" => "repo",
      "linear_projects" => [%{"id" => "p1", "name" => "App"}]
    }

    File.write!(file, Jason.encode!(%{"schema_version" => 1, "repositories" => [entry]}))
    :ok = Workspace.read_config(file)
  end

  defp json(conn) do
    {:ok, body, _} = Plug.Conn.read_body(conn)
    Jason.decode!(body)
  end
end
