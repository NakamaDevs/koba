defmodule Koba.WorkspaceTest do
  use Koba.DataCase, async: false

  alias Koba.Workspace

  @today Date.utc_today()

  defp local(path, parent, repository, commits) do
    %{
      "path" => path,
      "parent" => parent,
      "repository" => repository,
      "submodule" => false,
      "meta" => false,
      "worktrees" => 0,
      "last_commit_at" => "2026-12-20T10:00:00Z",
      "commits" => %{Date.to_iso8601(@today) => commits}
    }
  end

  defp remote(repository, issues, commits) do
    %{
      "repository" => repository,
      "url" => "https://github.com/#{repository}",
      "pushed_at" => "2026-12-21T10:00:00Z",
      "archived" => false,
      "issues" => issues,
      "pulls" => 1,
      "commits" => commits
    }
  end

  defp scan do
    fn ->
      %{
        repositories: [
          local(".", nil, "Example/workspace", 1),
          local("quiet", ".", "Example/quiet", 2),
          local("busy", ".", "example/Busy", 9),
          local("busy/part", "busy", "Other/part", 0)
        ],
        tickets: %{}
      }
    end
  end

  defp github,
    do: fn -> {:ok, [remote("Example/busy", 32, 40), remote("Example/cloud", 2, 5)]} end

  test "K3-AC2 the most active is first, and a child stays below its parent" do
    :ok = Workspace.observe(scan(), github())
    rows = Workspace.report().repositories

    assert Enum.map(rows, &{&1.name, &1.depth}) ==
             [{"workspace", 0}, {"busy", 1}, {"part", 2}, {"cloud", 1}, {"quiet", 1}]

    busy = Enum.at(rows, 1)
    assert busy.commits == 40
    assert busy.issues == 32
    assert busy.last_activity == ~U[2026-12-21 10:00:00Z]
    assert Enum.at(rows, 3).local? == false
    # Koba has no GitHub data for this owner, so it does not say zero.
    assert Enum.at(rows, 2).issues == nil
  end

  test "K3-AC4 an error of GitHub keeps the last counts and their time" do
    :ok = Workspace.observe(scan(), github())
    before = Workspace.report()

    assert {:error, {:http, 502}} = Workspace.observe(scan(), fn -> {:error, {:http, 502}} end)

    assert Workspace.report().github_read_at == before.github_read_at
    assert Workspace.report().totals.issues == 34
  end

  test "there is an empty report before the first read" do
    assert %{repositories: [], local_read_at: nil, github_read_at: nil} = Workspace.report()
    assert Workspace.with_progress("example/repo", []) == []
  end

  test "K6 reads the tickets of each repository that has open issues" do
    archived = %{remote("Example/old", 5, 0) | "archived" => true}
    {:ok, counts} = github().()

    :ok =
      Workspace.observe(scan(), fn -> {:ok, [remote("Example/none", 0, 1), archived | counts]} end)

    assert Workspace.sources() == ["Example/busy", "Example/cloud"]
  end
end
