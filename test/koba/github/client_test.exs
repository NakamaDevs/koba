defmodule Koba.GitHub.ClientTest do
  use ExUnit.Case, async: true

  alias Koba.GitHub.Client

  defp respond(conn, issues, page) do
    Req.Test.json(conn, %{
      data: %{
        repository: %{
          refs: %{nodes: [%{name: "server-v0.16.1"}]},
          issues: %{pageInfo: page, nodes: issues}
        }
      }
    })
  end

  defp issue_node(number) do
    %{
      number: number,
      title: "Synthetic #{number}",
      url: "https://example.test/issues/#{number}",
      createdAt: "2026-12-14T08:00:00Z",
      body: "Body",
      issueType: %{name: "Bug"},
      labels: %{nodes: [%{name: "component:server"}]},
      projectItems: %{
        nodes: [%{fieldValueByName: %{name: "In Progress", updatedAt: "2026-12-16T08:00:00Z"}}]
      },
      comments: %{
        nodes: [%{body: "Note", url: "https://example.test/c", createdAt: "2026-12-15T08:00:00Z"}]
      }
    }
  end

  test "reads the text of one issue" do
    Req.Test.stub(__MODULE__, fn conn ->
      comment = %{body: "Yes", author: %{login: "person"}}
      issue = %{title: "A", url: "https://x.test", body: "Text", comments: %{nodes: [comment]}}
      Req.Test.json(conn, %{data: %{repository: %{issue: issue}}})
    end)

    options = [token: "synthetic", plug: {Req.Test, __MODULE__}]
    assert {:ok, issue} = Client.issue("example/repo", 7, options)
    assert %{title: "A", body: "Text", comments: [%{author: "person", body: "Yes"}]} = issue

    Req.Test.stub(__MODULE__, &Req.Test.json(&1, %{data: %{repository: %{issue: nil}}}))
    assert Client.issue("example/repo", 8, options) == {:error, :not_found}
  end

  test "reads every page and normalizes the issues" do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      case Jason.decode!(body)["variables"]["after"] do
        nil -> respond(conn, [issue_node(1)], %{hasNextPage: true, endCursor: "next"})
        "next" -> respond(conn, [issue_node(2)], %{hasNextPage: false, endCursor: nil})
      end
    end)

    assert {:ok, %{issues: [first, second], tags: ["server-v0.16.1"]}} =
             Client.read("example/repo", token: "synthetic", plug: {Req.Test, __MODULE__})

    assert first.number == 1
    assert first.board_status == "In Progress"
    assert first.board_status_at == ~U[2026-12-16 08:00:00Z]
    assert first.type == "Bug"
    assert first.labels == ["component:server"]
    assert [%{body: "Note", created_at: ~U[2026-12-15 08:00:00Z]}] = first.comments
    assert second.number == 2
  end

  test "K1-AC3 sends only the read query" do
    parent = self()

    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(parent, {:request, conn.method, conn.request_path, Jason.decode!(body)["query"]})
      respond(conn, [], %{hasNextPage: false, endCursor: nil})
    end)

    assert {:ok, _} =
             Client.read("example/repo", token: "synthetic", plug: {Req.Test, __MODULE__})

    assert_received {:request, "POST", "/graphql", "query" <> _ = query}
    refute query =~ "mutation"
    refute_received {:request, _, _, _}
  end

  test "K1-AC3 the client has no function that writes" do
    assert Client.__info__(:functions) == [
             closed: 1,
             closed: 2,
             issue: 2,
             issue: 3,
             pulls: 2,
             pulls: 3,
             read: 1,
             read: 2,
             repositories: 1,
             repositories: 2,
             statuses: 1,
             statuses: 2
           ]
  end

  test "K22-AC1 reads the names of the statuses of the boards" do
    stub_board = fn conn ->
      Req.Test.json(conn, %{
        data: %{
          repository: %{
            projectsV2: %{
              nodes: [
                %{field: %{options: [%{name: "Todo"}, %{name: "Ready"}]}},
                %{field: %{options: [%{name: "Ready"}]}},
                %{field: nil},
                nil
              ]
            }
          }
        }
      })
    end

    assert Client.statuses("example/app", token: "synthetic", plug: stub_board) ==
             {:ok, ["Todo", "Ready"]}
  end

  test "an HTTP error and a GraphQL error are errors" do
    Req.Test.stub(__MODULE__, &Plug.Conn.send_resp(&1, 502, "bad gateway"))
    options = [token: "synthetic", plug: {Req.Test, __MODULE__}, retry: false]
    assert {:error, {:http, 502}} = Client.read("example/repo", options)

    Req.Test.stub(__MODULE__, &Req.Test.json(&1, %{errors: [%{message: "limit"}]}))
    assert {:error, {:graphql, ["limit"]}} = Client.read("example/repo", options)
  end

  test "K9-AC1 reads the tickets when the token has no access to project boards" do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      if Jason.decode!(body)["query"] =~ "projectItems" do
        message = "The 'name' field requires one of the following scopes: ['read:project']"
        Req.Test.json(conn, %{errors: [%{message: message}]})
      else
        node = Map.delete(issue_node(1), :projectItems)
        respond(conn, [node], %{hasNextPage: false, endCursor: nil})
      end
    end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:ok, %{issues: [issue], tags: ["server-v0.16.1"]}} =
                 Client.read("example/repo", token: "synthetic", plug: {Req.Test, __MODULE__})

        assert {issue.number, issue.board_status} == {1, nil}
      end)

    assert log =~ "read:project"
  end

  test "K3-AC3 reads the counts of the repositories of an owner, on every page" do
    parent = self()

    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      %{"query" => query, "variables" => variables} = Jason.decode!(body)
      send(parent, {:query, query})

      node = %{
        nameWithOwner: "Example/#{variables["after"] || "first"}",
        url: "https://example.test",
        isArchived: false,
        pushedAt: "2026-12-21T10:00:00Z",
        issues: %{totalCount: 32},
        pullRequests: %{totalCount: 5},
        defaultBranchRef:
          if(variables["after"], do: nil, else: %{target: %{history: %{totalCount: 7}}})
      }

      page = %{hasNextPage: variables["after"] == nil, endCursor: "second"}

      Req.Test.json(conn, %{
        data: %{repositoryOwner: %{repositories: %{pageInfo: page, nodes: [node]}}}
      })
    end)

    assert {:ok, [first, second]} =
             Client.repositories("Example", token: "synthetic", plug: {Req.Test, __MODULE__})

    assert %{"repository" => "Example/first", "issues" => 32, "pulls" => 5, "commits" => 7} =
             first

    # An empty repository has no default branch.
    assert %{"repository" => "Example/second", "commits" => 0} = second
    assert_received {:query, "query" <> _ = query}
    refute query =~ "mutation"
  end

  test "K10 reads the open pull requests, and the merged ones until the last read" do
    Req.Test.stub(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      %{"query" => query, "variables" => variables} = Jason.decode!(body)
      refute query =~ "mutation"

      node = fn number, updated, changes ->
        Map.merge(
          %{
            number: number,
            title: "Synthetic",
            url: "https://example.test/pull/#{number}",
            isDraft: false,
            headRefName: "fix/app-7",
            baseRefName: "main",
            updatedAt: updated,
            mergedAt: updated,
            headRefOid: "abc",
            isCrossRepository: false,
            mergeCommit: %{oid: "def"},
            closingIssuesReferences: %{
              nodes: [%{number: 7, repository: %{nameWithOwner: "example/repo"}}]
            }
          },
          changes
        )
      end

      open = %{
        mergedAt: nil,
        mergeCommit: nil,
        mergeable: "CONFLICTING",
        reviewDecision: "CHANGES_REQUESTED",
        commits: %{nodes: [%{commit: %{statusCheckRollup: %{state: "FAILURE"}}}]}
      }

      nodes =
        case variables["states"] do
          ["OPEN"] ->
            [node.(1, "2026-01-01T08:00:00Z", open)]

          ["MERGED"] ->
            [node.(2, "2026-12-20T08:00:00Z", %{}), node.(3, "2026-12-01T08:00:00Z", %{})]
        end

      page = %{hasNextPage: variables["states"] == ["MERGED"], endCursor: "next"}

      Req.Test.json(conn, %{data: %{repository: %{pullRequests: %{pageInfo: page, nodes: nodes}}}})
    end)

    options = [token: "synthetic", plug: {Req.Test, __MODULE__}]
    assert {:ok, [open, merged]} = Client.pulls("example/repo", ~U[2026-12-10 08:00:00Z], options)

    assert %{"number" => 1, "conflict" => true, "checks" => "FAILURE", "merged_at" => nil} = open
    assert %{"review" => "CHANGES_REQUESTED", "closes" => ["example/repo#7"]} = open
    assert %{"number" => 2, "conflict" => false, "checks" => nil} = merged
    assert %{"head" => "abc", "merge_commit" => "def", "fork" => false} = merged
    assert open["merge_commit"] == nil
  end

  test "K5-AC1 reads the closed tickets" do
    Req.Test.stub(__MODULE__, fn conn ->
      node = %{
        number: 9,
        title: "Old",
        url: "https://example.test/9",
        closedAt: "2026-12-20T10:00:00Z"
      }

      page = %{hasNextPage: false, endCursor: nil}
      Req.Test.json(conn, %{data: %{repository: %{issues: %{pageInfo: page, nodes: [node]}}}})
    end)

    assert {:ok, [%{"number" => 9, "title" => "Old", "closed_at" => "2026-12-20T10:00:00Z"}]} =
             Client.closed("example/repo", token: "synthetic", plug: {Req.Test, __MODULE__})
  end
end
