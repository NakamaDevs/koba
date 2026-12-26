defmodule Koba.Linear.ClientTest do
  use ExUnit.Case, async: true

  alias Koba.Linear.Client

  @options [key: "synthetic", plug: {Req.Test, __MODULE__}]

  defp issue_node(number, more \\ %{}) do
    Map.merge(
      %{
        identifier: "APP-#{number}",
        previousIdentifiers: [],
        title: "Synthetic #{number}",
        url: "https://example.test/APP-#{number}",
        createdAt: "2026-12-14T08:00:00.123Z",
        startedAt: nil,
        completedAt: nil,
        canceledAt: nil,
        description: nil,
        state: %{name: "Backlog", type: "backlog"},
        project: %{id: "p1"},
        labels: %{nodes: [%{name: "bug"}]},
        attachments: %{nodes: []},
        comments: %{nodes: []}
      },
      more
    )
  end

  defp stub(parent \\ self(), fun) do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      body = Jason.decode!(body)
      send(parent, {:request, body, conn})
      Req.Test.json(conn, fun.(body["variables"]))
    end)
  end

  defp page(nodes, next \\ nil),
    do: %{
      data: %{issues: %{nodes: nodes, pageInfo: %{hasNextPage: next != nil, endCursor: next}}}
    }

  test "K7-AC1 reads every page of the open issues of the projects" do
    review =
      issue_node(2, %{
        previousIdentifiers: ["OLD-9"],
        startedAt: "2026-12-16T08:00:00.000Z",
        state: %{name: "In Review", type: "started"},
        attachments: %{
          nodes: [%{url: "https://github.com/Example/App/pull/4"}, %{url: "https://example.test"}]
        },
        comments: %{
          nodes: [
            %{body: "Note", url: "https://example.test/c", createdAt: "2026-12-15T08:00:00Z"}
          ]
        }
      })

    stub(fn
      %{"after" => nil} -> page([issue_node(1)], "next")
      %{"after" => "next"} -> page([review])
    end)

    assert {:ok, [one, two]} = Client.open(["p1", "p2"], %{}, @options)

    assert_received {:request,
                     %{
                       "query" => query,
                       "variables" => %{"filter" => %{"project" => project} = filter}
                     }, conn}

    assert query =~ ~r/\A\s*query/
    refute query =~ "mutation"
    assert project == %{"id" => %{"in" => ["p1", "p2"]}}
    refute Map.has_key?(filter, "or")
    assert Plug.Conn.get_req_header(conn, "authorization") == ["synthetic"]

    assert %{project: "p1", pulls: [], issue: %{number: "APP-1", board_status: "Todo", body: ""}} =
             one

    assert two.pulls == ["example/app"]
    assert [<<"https://github.com/", _::binary>>] = two.issue.links
    assert %{board_status: "In review", aliases: ["OLD-9"], labels: ["bug"]} = two.issue
    assert two.issue.board_status_at == ~U[2026-12-16 08:00:00Z]
    assert [%{body: "Note", created_at: ~U[2026-12-15 08:00:00Z]}] = two.issue.comments
  end

  test "a status gets its meaning from the file, a known name, or its type" do
    states = [
      {"Ready for QA", "started"},
      {"in qa", "started"},
      {"Cooking", "started"},
      {"Icebox", "backlog"},
      {"Inbox", "triage"},
      {"Next", "unstarted"}
    ]

    nodes =
      for {{name, type}, n} <- Enum.with_index(states),
          do: issue_node(n, %{state: %{name: name, type: type}})

    stub(fn _ -> page(nodes) end)

    {:ok, found} =
      Client.open(["p1"], %{"statuses" => %{"Ready for QA" => "Manual testing"}}, @options)

    assert Enum.map(found, & &1.issue.board_status) ==
             ["Manual testing", "In QA", "In Progress", "Todo", "Todo", "Todo"]
  end

  test "K8-AC1 reads only the active tickets when the file says so" do
    stub(fn _ -> page([]) end)
    assert {:ok, []} = Client.open(["p1"], %{"tickets" => "active"}, @options)
    assert_received {:request, %{"variables" => %{"filter" => %{"or" => [cycle, state]}}}, _}
    assert cycle == %{"cycle" => %{"isActive" => %{"eq" => true}}}
    assert state == %{"state" => %{"type" => %{"eq" => "started"}}}
  end

  test "K8-AC2 reads issues by number, a hundred at a time" do
    stub(fn %{"filter" => %{"number" => %{"in" => [first | _]}}} ->
      page([issue_node(first, %{project: nil})])
    end)

    numbers = for n <- 1..150, do: "APP-#{n}"
    assert {:ok, [one, two]} = Client.numbered(numbers, %{}, @options)
    assert {one.issue.number, one.project, two.issue.number} == {"APP-1", nil, "APP-101"}
    assert Client.numbered([], %{}, @options) == {:ok, []}
  end

  test "K9-AC2 keeps a completed project only when it has open issues" do
    project = fn id, type, issues ->
      %{id: id, name: id, description: "", status: %{type: type}, issues: %{nodes: issues}}
    end

    projects = [
      project.("started", "started", []),
      project.("left", "completed", [%{id: "issue"}]),
      project.("done", "completed", [])
    ]

    Req.Test.stub(__MODULE__, fn conn ->
      Req.Test.json(conn, %{
        data: %{
          organization: %{urlKey: "example"},
          teams: %{nodes: [%{key: "APP"}]},
          projects: %{pageInfo: %{hasNextPage: false, endCursor: nil}, nodes: projects}
        }
      })
    end)

    assert {:ok, %{workspace: "example", teams: ["APP"], projects: found}} =
             Client.workspace(@options)

    assert Enum.map(found, & &1["id"]) == ["started", "left"]
  end

  test "K22-AC1 reads the open states of the teams of the projects" do
    stub(fn %{"id" => id} ->
      states = [%{name: "Ready", type: "unstarted"}, %{name: id, type: "started"}]
      states = [%{name: "Done", type: "completed"} | states]
      %{data: %{project: %{teams: %{nodes: [%{states: %{nodes: states}}]}}}}
    end)

    assert {:ok, states} = Client.states(["p1", "p2"], @options)
    assert Enum.map(states, & &1["name"]) == ["Ready", "p1", "p2"]
    assert Client.meaning(hd(states), %{}) == "Todo"
    assert Client.meaning(hd(states), %{"Ready" => "In QA"}) == "In QA"
  end

  test "no project needs no request" do
    assert Client.open([], %{}, @options) == {:ok, []}
  end

  test "K7-AC6 a missing key and an error have a name" do
    assert Client.open(["p1"], %{}, Keyword.put(@options, :key, nil)) == {:error, :no_linear_key}
    stub(fn _ -> %{errors: [%{message: "Bad"}]} end)
    assert Client.open(["p1"], %{}, @options) == {:error, {:graphql, ["Bad"]}}
  end

  test "gives the closed issues of the numbers, also after a move to another team" do
    closed = %{state: %{name: "Done", type: "completed"}, completedAt: "2026-12-20T08:00:00.000Z"}
    moved = issue_node(30, closed)

    stub(fn
      %{"team" => "APP", "numbers" => [1, 2]} -> page([issue_node(1, closed), issue_node(2)])
      %{"team" => "OLD"} -> page([])
      %{"id" => "OLD-9"} -> %{data: %{issue: moved}}
      %{"id" => "OLD-8"} -> %{errors: [%{message: "Entity not found: Issue"}], data: nil}
    end)

    assert {:ok, found} = Client.closed(["APP-1", "APP-2", "OLD-8", "OLD-9"], @options)

    assert Enum.map(found, &{&1["number"], &1["title"], &1["closed_at"]}) == [
             {"APP-1", "Synthetic 1", "2026-12-20T08:00:00.000Z"},
             {"OLD-9", "Synthetic 30", "2026-12-20T08:00:00.000Z"}
           ]
  end

  test "K12 reads the projects and the activity, with queries only" do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      %{"query" => query, "variables" => variables} = Jason.decode!(body)
      refute query =~ "mutation"
      field = if query =~ "projects(", do: :projects, else: :issues
      if field == :issues, do: assert(%{"filter" => %{"or" => [_, _]}} = variables)

      Req.Test.json(conn, %{
        data: %{field => %{nodes: [%{id: "one"}], pageInfo: %{hasNextPage: false}}}
      })
    end)

    assert {:ok, [%{"id" => "one"}]} = Client.projects(@options)
    assert {:ok, [%{"id" => "one"}]} = Client.activity(~U[2026-12-25 09:00:00Z], @options)
  end
end
