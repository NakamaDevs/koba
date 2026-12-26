defmodule Koba.InstructionsTest do
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.{GitFixture, Instructions}
  alias Koba.Work.Steps

  setup do
    %{root: agents!()}
  end

  defp read, do: Instructions.read("example/repo")

  test "K19-AC1 a repository without files" do
    assert read() == {:ok, %{parent: nil, children: [], note: nil}}
  end

  test "K19-AC2 the parent and the children, with their paths", %{root: root} do
    instructions!(root, %{
      ".koba/spec.md" => "Specs are short\n",
      ".koba/steps/07.md" => "Test first\n",
      "apps/web/.koba/plan.md" => "Plan the page\n",
      "apps/web/.koba/steps/20.md" => "Skip this step.\n",
      "apps/api/.koba/steps/01.md" => "Ä text\n"
    })

    assert {:ok, %{parent: parent, children: [api, web], note: nil}} = read()
    assert parent.name == ""
    assert parent.spec == %{path: ".koba/spec.md", text: "Specs are short", program: nil}
    assert parent.plan == nil
    assert parent.steps == %{7 => %{path: ".koba/steps/07.md", text: "Test first", program: nil}}
    assert {api.name, api.steps[1].text} == {"apps/api", "Ä text"}
    assert {web.name, web.plan.path} == {"apps/web", "apps/web/.koba/plan.md"}
    assert web.steps[20].text == "Skip this step."
  end

  test "K23-AC39 the line after the program gives it more time", %{root: root} do
    instructions!(root, %{
      ".koba/steps/09.md" => "Program: mise run verify\nLimit: 120 minutes\nCorrect it.\n",
      ".koba/steps/07.md" => "Limit: 5 minutes"
    })

    assert {:ok, %{parent: %{steps: steps}}} = read()
    assert %{program: "mise run verify", limit: 7200, text: "Correct it."} = steps[9]
    refute is_map_key(steps[7], :limit)

    for wrong <- ["0", "1441", "long", ""] do
      instructions!(root, %{".koba/steps/09.md" => "Program: true\nLimit: #{wrong}"})
      assert {:error, message} = read()
      assert message =~ ".koba/steps/09.md needs a number of minutes"
    end
  end

  test "K23-AC4 K23-AC5 the program of a step is from the default branch", %{root: root} do
    instructions!(root, %{
      ".koba/spec.md" => "Program: this is only a text",
      ".koba/steps/09.md" => "Program: mise run verify\nCorrect each failure.\n",
      ".koba/steps/12.md" => "Program: koba:push-main",
      ".koba/steps/07.md" => "Test first.\nProgram: not in the first line",
      "apps/web/.koba/steps/09.md" => "Program:  npm test  \n"
    })

    # A change in the clone, as in a worktree, does not count.
    file = Path.join(root, "workspace/repo/.koba/steps/09.md")
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, "Program: rm -rf build")

    assert {:ok, %{parent: parent, children: [web]}} = read()
    assert parent.spec.program == nil and parent.spec.text =~ "Program:"
    assert parent.steps[9].program == "mise run verify"
    assert parent.steps[9].text == "Correct each failure."
    assert {parent.steps[12].program, parent.steps[12].text} == {"koba:push-main", ""}
    assert parent.steps[7].program == nil

    # The root is first, and then each part of the ticket.
    assert [
             %{part: "", program: "mise run verify"},
             %{part: "apps/web", program: "npm test", path: "apps/web/.koba/steps/09.md"}
           ] = Steps.programs(9, [parent, web])

    assert Steps.programs(7, [parent, web]) == []
  end

  test "K23-AC23 a program line without a program is an error", %{root: root} do
    instructions!(root, %{".koba/steps/09.md" => "Program:\nCorrect each failure."})
    assert read() == {:error, ".koba/steps/09.md names no program after `Program:`"}
  end

  test "who does a step" do
    kinds = Enum.group_by(1..20, &Steps.kind/1)
    assert kinds.program == [6, 9, 12, 13, 14, 17]
    assert kinds.program_first == [1, 8, 16, 19, 20]
    assert kinds.claude == [2, 3, 5, 7, 10, 11]
    assert kinds.owner == [4, 15, 18]
  end

  test "other names, folders of packages, links, and empty files are not instructions", %{
    root: root
  } do
    File.mkdir_p!(Path.join(root, "source/.koba/steps"))
    File.ln_s!("/etc/hosts", Path.join(root, "source/.koba/steps/03.md"))

    instructions!(root, %{
      ".koba/notes.md" => "x",
      ".koba/steps/7.md" => "x",
      ".koba/steps/00.md" => "x",
      ".koba/steps/+7.md" => "x",
      ".koba/steps/21.md" => "x",
      ".koba/steps/old/07.md" => "x",
      ".koba/steps/08.md" => "",
      ".koba/steps/09.md" => " \n",
      "deps/a/.koba/steps/07.md" => "x",
      "web/node_modules/a/.koba/steps/07.md" => "x",
      ".worktrees/a/.koba/steps/07.md" => "x",
      ".koba/a/.koba/steps/07.md" => "x"
    })

    assert read() == {:ok, %{parent: nil, children: [], note: nil}}
  end

  test "colors in the settings of Git change nothing", %{root: root} do
    instructions!(root, %{".koba/steps/07.md" => "Test first"})
    GitFixture.git!(Path.join(root, "workspace/repo"), ~w(config color.ui always))
    assert {:ok, %{parent: %{steps: %{7 => %{text: "Test first"}}}}} = read()
  end

  test "K19-AC9 a long file is an error with its path and the limit", %{root: root} do
    instructions!(root, %{"apps/web/.koba/steps/07.md" => String.duplicate("a", 4_000)})
    assert {:ok, %{children: [_]}} = read()

    instructions!(root, %{"apps/web/.koba/steps/07.md" => String.duplicate("a", 4_001)})
    assert {:error, message} = read()
    assert message =~ "apps/web/.koba/steps/07.md"
    assert message =~ "4,000 bytes"
  end

  test "only the default branch of the server counts", %{root: root} do
    clone = Path.join(root, "workspace/repo")
    File.mkdir_p!(Path.join(clone, ".koba/steps"))
    File.write!(Path.join(clone, ".koba/steps/07.md"), "Not pushed")
    GitFixture.git!(clone, ["add", "-A"])
    GitFixture.git!(clone, ["commit", "-q", "-m", "local"])
    assert {:ok, %{parent: nil}} = read()
  end

  test "a repository without a clone or a default branch gives a note", %{root: root} do
    assert {:ok, %{parent: nil, children: [], note: "Koba knows no clone" <> _}} =
             Instructions.read("example/other")

    GitFixture.git!(Path.join(root, "workspace/repo"), ~w(update-ref -d refs/remotes/origin/main))
    assert {:ok, %{parent: nil, children: [], note: "The clone has no" <> _}} = read()
  end

  test "K19-AC11 Koba can use its own files, and AGENTS.md names them", %{root: root} do
    paths = Path.wildcard(".koba/**/*.md", match_dot: true)
    instructions!(root, Map.new(paths, &{&1, File.read!(&1)}))
    assert {:ok, %{parent: parent, children: []}} = read()

    used = [parent.spec, parent.plan | Map.values(parent.steps)]
    assert used |> Enum.map(& &1.path) |> Enum.sort() == Enum.sort(paths)

    agents = File.read!("AGENTS.md")
    for name <- [".koba/spec.md", ".koba/plan.md", ".koba/steps/"], do: assert(agents =~ name)
    assert agents =~ "apps/web/.koba/steps/07.md"
  end

  test "K19-AC5 only the named parts that exist" do
    children = [%{name: "apps/api"}, %{name: "apps/web"}]

    assert Instructions.parts(children, ["apps/web", "../other", "no/such"]) == [
             %{name: "apps/web"}
           ]

    assert Instructions.parts(children, []) == []
  end
end
