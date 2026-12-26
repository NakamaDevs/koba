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

  @file_text """
  {"schema_version": 1, "linear": {"teams": ["APP"]}, "repositories": [
    {"repository": "Example/quiet", "github_issues": false,
     "linear_projects": [{"id": "p", "name": "Quiet"}]},
    {"repository": "Example/busy", "github_issues": false},
    {"repository": "Friend/remote"}]}
  """

  @tag :tmp_dir
  test "K7 the file selects the trackers, and K7-AC4 an error keeps the last file", %{
    tmp_dir: root
  } do
    path = Path.join(root, "koba.json")
    File.write!(path, @file_text)
    assert :ok = Workspace.read_config(path)
    :ok = Workspace.observe(scan(), github())

    assert Workspace.sources() == ["Example/cloud", "Example/quiet"]
    rows = Map.new(Workspace.report().repositories, &{&1.name, &1})
    assert rows["quiet"].linear_projects == [%{"id" => "p", "name" => "Quiet"}]
    # A repository of the file has a row, also when it is not on this computer.
    assert %{local?: false} = rows["remote"]

    File.write!(path, "{")
    assert {:error, message} = Workspace.read_config(path)
    assert Workspace.report().config_error == message
    assert Workspace.sources() == ["Example/cloud", "Example/quiet"]
  end

  test "K26 gives one folder for each repository, and a submodule only without a clone" do
    Workspace.observe(
      fn ->
        %{
          repositories: [
            %{local("a/part", "a", "Example/part", 0) | "submodule" => true},
            %{local("a/only", "a", "Example/only", 0) | "submodule" => true},
            local("part", ".", "example/Part", 0),
            local("part-2", ".", "Example/part", 0),
            local("no-remote", ".", nil, 0),
            local("no-remote-2", ".", nil, 0)
          ],
          tickets: %{}
        }
      end,
      fn -> {:ok, []} end
    )

    root = Application.fetch_env!(:koba, :workspace)

    assert Enum.sort(Workspace.folders()) == [
             {"Example/only", Path.join(root, "a/only")},
             {"example/Part", Path.join(root, "part")},
             {"no-remote", Path.join(root, "no-remote")},
             {"no-remote-2", Path.join(root, "no-remote-2")}
           ]
  end

  @tag :tmp_dir
  test "K8-AC2 a branch with a Linear number makes its repository a source", %{tmp_dir: root} do
    path = Path.join(root, "koba.json")
    File.write!(path, @file_text)
    :ok = Workspace.read_config(path)
    tickets = %{"example/busy" => %{"work" => %{"APP-1" => [%{}]}, "named" => %{}}}
    :ok = Workspace.observe(fn -> %{scan().() | tickets: tickets} end, github())
    assert "Example/busy" in Workspace.sources()
  end

  test "K7-AC2 an old number of a moved issue still finds its work" do
    work = [%{"branch" => "OLD-1", "folder" => nil, "commits" => 2, "changes" => 0}]

    tickets = %{
      "example/repo" => %{"work" => %{"OLD-1" => work}, "named" => %{"OLD-2" => "main"}}
    }

    :ok = Workspace.observe(fn -> %{repositories: [], tickets: tickets} end, fn -> {:ok, []} end)

    ticket = fn number, old ->
      %Koba.Tickets.Ticket{number: number, aliases: [old], title: "T", url: "u", finding: nil}
    end

    assert [%{work: ^work, step: %{number: 8}}, %{work: [], step: %{number: 13}}] =
             Workspace.with_progress("example/repo", [
               ticket.("APP-1", "OLD-1"),
               ticket.("APP-2", "OLD-2")
             ])
  end
end
