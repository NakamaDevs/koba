defmodule Koba.Setup.DraftTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture

  alias Koba.Config
  alias Koba.Setup.{Draft, Proposal}

  @moduletag :tmp_dir

  setup %{tmp_dir: root} do
    clone = repository!(Path.join(root, "workspace/app"), "git@github.com:Example/app.git")
    git!(clone, ~w(update-ref refs/remotes/origin/main HEAD))
    git!(clone, ~w(symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main))
    %{clone: clone}
  end

  defp write!(clone, path, text) do
    file = Path.join(clone, path)
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, text)
  end

  defp config(entry \\ nil, more \\ %{}) do
    entries = if entry, do: [Map.put(entry, "repository", "Example/app")], else: []
    file = Map.merge(%{"schema_version" => 1, "repositories" => entries}, more)
    {:ok, config} = Config.normalize(file)
    config
  end

  defp draft(clone, config \\ config(), statuses \\ %{}) do
    found = %{
      repositories: [
        %{"path" => "app", "repository" => "Example/app", "submodule" => false, "parent" => "."}
      ],
      github: [%{"repository" => "Example/app", "issues" => 3, "archived" => false}],
      projects: [
        %{"id" => "p1", "name" => "Mobile", "description" => ""},
        %{"id" => "p2", "name" => "Web", "description" => ""}
      ],
      teams: ["APP"],
      workspace: "example",
      owners: ["Example"],
      related: %{}
    }

    read = fn _projects -> Map.merge(%{github: {:ok, []}, linear: {:ok, []}}, statuses) end
    {:ok, draft} = Draft.new(config, found, "example/app", clone, read)
    draft
  end

  defp row(draft, field), do: Enum.find(Draft.rows(draft), &(&1.field == field))

  defp entry(draft) do
    {:ok, config} = Draft.config(draft)
    Config.find(config, "Example/app")
  end

  defp change!(draft, field, text) do
    {:ok, draft} = Draft.change(draft, field, text)
    draft
  end

  test "K22-AC1 finds the six values, each with its source", %{clone: clone} do
    write!(
      clone,
      ".nakama/repository.toml",
      ~s([linear]\nteam = "APP"\nproject = "mobile" # name\n)
    )

    git!(clone, ~w(branch feat/APP-1-one))
    git!(clone, ~w(branch fix/APP-2-two))
    git!(clone, ~w(branch person/APP-3))
    git!(clone, ~w(branch other))
    git!(clone, ~w(worktree add -q -b feat/GH-4-four ../copies/four))
    git!(clone, ~w(worktree add -q -b feat/GH-5-five .worktrees/five))
    git!(clone, ~w(worktree add -q -b feat/GH-6-six .worktrees/six))

    statuses = %{
      github: {:ok, ["In review", "Ready"]},
      linear: {:ok, [%{"name" => "Building", "type" => "started"}]}
    }

    draft = draft(clone, config(), statuses)
    toml = ".nakama/repository.toml"

    assert %{value: "Linear and GitHub issues", source: source} = row(draft, "tracker")
    assert source == "#{toml}, and Linear, and GitHub, open issues: 3"
    assert %{value: "Mobile", source: ^toml <> ", and Linear"} = row(draft, "project")
    assert %{value: "main", source: "Git, origin/HEAD"} = row(draft, "default_branch")

    assert %{value: "{type}/{ticket}-{title}", source: "Git, 5 of 6 branches with a ticket"} =
             row(draft, "branch_names")

    assert %{value: ".worktrees", source: "Git, 2 of 3 worktrees"} = row(draft, "worktrees")

    assert row(draft, "statuses").value == """
           Ready = Koba does not know it
           Building = In Progress (the type in Linear)
           The same name in Koba: In review\
           """

    # Koba uses these values by itself, so the file does not name them.
    {:ok, config} = Draft.config(draft)
    refute Config.encode(config) =~ ~r/default_branch|branch_names|worktrees/
    assert %{"path" => "app", "github_issues" => true} = entry(draft)
  end

  test "K22-AC1 says what it did not find", %{clone: clone} do
    git!(clone, ~w(symbolic-ref -d refs/remotes/origin/HEAD))
    write!(clone, ".branch-policy", "LINEAR_TEAM_KEY=APP\nLINEAR_PROJECT_NAME=Gone\n")
    draft = draft(clone, config(), %{github: {:error, {:graphql, ["No access."]}}})

    assert %{value: nil, source: "Koba uses main"} = row(draft, "default_branch")
    assert %{value: nil, source: "Koba uses .worktrees"} = row(draft, "worktrees")
    assert %{value: nil, source: ".branch-policy names Gone" <> _} = row(draft, "project")
    assert row(draft, "statuses").value =~ "GitHub: Koba could not read the statuses, No access."
    # Without a clone, only the trackers have an answer.
    assert %{value: "GitHub issues"} = row(draft(nil), "tracker")
  end

  test "K22-AC2 the value of the owner stays, and the other one is visible", %{clone: clone} do
    git!(clone, ~w(branch work/APP-1_one))
    web = %{"id" => "p2", "name" => "Web"}
    write!(clone, ".nakama/repository.toml", ~s(project = "Mobile"\n))

    old =
      config(%{"default_branch" => "dev", "github_issues" => false, "linear_projects" => [web]})

    draft = draft(clone, old)

    assert %{value: "dev", source: "koba.json", other: "main (Git, origin/HEAD)"} =
             row(draft, "default_branch")

    assert %{value: "Web", source: "koba.json", other: "Mobile" <> _} = row(draft, "project")

    assert %{"default_branch" => "dev", "linear_projects" => [^web], "github_issues" => false} =
             entry(draft)

    # A yes saves the form that changes what Koba does.
    assert entry(draft)["branch_names"] == "work/{ticket}_{title}"
  end

  test "K22-AC3 corrects each value by hand, and goes back", %{clone: clone} do
    draft =
      clone
      |> draft(config(), %{github: {:ok, ["Ready", "Next"]}})
      |> change!("default_branch", "dev")
      |> change!("branch_names", "{ticket}/{title}")
      |> change!("worktrees", "../copies")
      |> change!("statuses", "Ready = Manual testing; Next = Todo")
      |> change!("project", "web, p1")
      |> change!("tracker", "linear")

    assert %{
             "default_branch" => "dev",
             "branch_names" => "{ticket}/{title}",
             "worktrees" => "../copies",
             "statuses" => %{"Ready" => "Manual testing", "Next" => "Todo"},
             "linear_projects" => [%{"id" => "p2"}, %{"id" => "p1"}],
             "github_issues" => false
           } = entry(draft)

    assert row(draft, "default_branch").source == "you, not saved yet"

    back =
      draft
      |> change!("default_branch", "found")
      |> change!("statuses", "Next = found")
      |> change!("tracker", "found")

    assert %{
             "default_branch" => nil,
             "statuses" => %{"Ready" => "Manual testing"},
             "github_issues" => true,
             "linear_projects" => []
           } = entry(back)

    for {field, text, message} <- [
          {"default_branch", "a b", "default_branch"},
          {"branch_names", "{type}/{title}", "{ticket}"},
          {"worktrees", "/tmp/x", "relative"},
          {"statuses", "Ready", "Their name"},
          {"statuses", "Ready = Nothing", "not a status"},
          {"project", "Unknown", "did not give"},
          {"tracker", "jira", "github, linear, or both"},
          {"color", "red", "does not know color"},
          {"worktrees", "", "Write a value"}
        ] do
      assert {:error, error} = Draft.change(draft, field, text)
      assert error =~ message
    end

    assert {:error, "First change the project"} = Draft.change(draft(clone), "tracker", "linear")
  end

  test "K22-AC4 a path of the owner wins, and stays in the repository", %{
    clone: clone,
    tmp_dir: root
  } do
    write!(clone, ".nakama/repository.toml", ~s(project = "Mobile"\n))

    write!(clone, "docs/delivery.yaml", """
    # project: Mobile
    project: Web
    default_branch: 'dev'
    worktrees: "/outside"
    password: hidden
    """)

    draft = clone |> draft() |> change!("path", "docs/delivery.yaml")
    assert %{value: "Web", source: "docs/delivery.yaml, and Linear"} = row(draft, "project")
    assert %{value: "dev", source: "docs/delivery.yaml"} = row(draft, "default_branch")
    assert %{value: nil, source: "docs/delivery.yaml has a value" <> _} = row(draft, "worktrees")
    refute inspect(Draft.rows(draft)) =~ "hidden"

    assert %{"sources" => ["docs/delivery.yaml"], "default_branch" => "dev"} = entry(draft)

    write!(root, "secret.toml", ~s(project = "Web"\n))
    File.ln_s!(Path.join(root, "secret.toml"), Path.join(clone, "link.toml"))
    write!(clone, "long.toml", String.duplicate("x", 100_001))

    for {path, message} <- [
          {"../../secret.toml", "not in the repository"},
          {Path.join(root, "secret.toml"), "not in the repository"},
          {"link.toml", "not in the repository"},
          {"docs", "not a file"},
          {"none.toml", "no such file"},
          {"long.toml", "100 KB"}
        ] do
      assert {:error, error} = Draft.change(draft, "path", path)
      assert error =~ message
    end
  end

  test "K22-AC5 K22-AC6 a proposal gives a new draft, or refuses all of it", %{clone: clone} do
    draft = draft(clone)
    test = self()

    answer = fn changes ->
      fn input, directory ->
        send(test, {:input, input, directory})
        changes = for {field, value} <- changes, do: %{"field" => field, "value" => value}
        {:ok, %{"summary" => "Done", "changes" => changes}, 0.1}
      end
    end

    good = answer.([{"default_branch", "dev"}, {"project", "p2"}])
    assert {:ok, new, "Done", 0.1} = Proposal.ask(draft, "We merge to dev", good)
    assert %{"default_branch" => "dev", "linear_projects" => [%{"id" => "p2"}]} = entry(new)
    assert entry(draft)["default_branch"] == nil

    assert_received {:input, "We merge to dev\n\n<data>" <> data, ^clone}
    assert data =~ "Manual testing"
    assert data =~ "Mobile"

    bad = answer.([{"default_branch", "dev"}, {"project", "invented"}])
    assert {:error, "The proposal is not valid: " <> _} = Proposal.ask(draft, "x", bad)
    assert Proposal.ask(draft, "x", fn _, _ -> {:error, "down"} end) == {:error, "down"}
  end
end
