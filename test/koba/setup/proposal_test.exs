defmodule Koba.Setup.ProposalTest do
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.Config
  alias Koba.Setup.{Draft, Proposal}

  setup do
    root = agents!()

    found = %{
      repositories: [],
      github: [],
      projects: [],
      teams: [],
      workspace: nil,
      owners: ["example"],
      related: %{}
    }

    {:ok, config} = Config.load(Path.join(root, "koba.json"))
    read = fn _ -> %{github: {:ok, []}, linear: {:ok, []}} end
    clone = Path.join(root, "workspace/repo")
    {:ok, draft} = Draft.new(config, found, "example/repo", clone, read)
    %{root: root, draft: draft}
  end

  test "K22-AC5 the model has only tools to read, and its answer is a draft", context do
    %{root: root, draft: draft} = context
    changes = [%{field: "worktrees", value: "../copies"}]
    answer = %{structured_output: %{summary: "Done", changes: changes}, total_cost_usd: 0.1}
    File.write!(Path.join(root, "plan.json"), Jason.encode!(answer))
    before = File.read!(Path.join(root, "koba.json"))

    # The default place does not matter for this command.
    :ok = Koba.Work.save_setting(place: "rex", server: nil, folders: %{})
    assert {:ok, new, "Done", 0.1} = Proposal.ask(draft, "Beside the clone")
    assert {:ok, config} = Draft.config(new)
    assert Config.worktrees(config, "example/repo") == "../copies"
    assert File.read!(Path.join(root, "koba.json")) == before

    arguments = File.read!(Path.join(root, "plan.args"))
    assert arguments =~ "--tools\nRead,Glob,Grep\n"
    assert arguments =~ "Read(**/.env*"
    assert File.read!(Path.join(root, "plan.prompt")) =~ "Beside the clone"
    refute File.exists?(Path.join(root, "rex.log"))
  end

  test "K22-AC6 a program that fails gives its error", %{root: root, draft: draft} do
    File.write!(Path.join(root, "break"), "")
    assert {:error, "The model failed: It broke" <> _} = Proposal.ask(draft, "x")
  end
end
