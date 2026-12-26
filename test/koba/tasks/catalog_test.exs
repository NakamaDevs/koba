defmodule Koba.Tasks.CatalogTest do
  use KobaWeb.ConnCase, async: false

  import Koba.GitFixture
  import Phoenix.LiveViewTest

  alias Koba.Tasks.Catalog

  setup do
    root = Path.join(System.tmp_dir!(), "koba-catalog-test-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)

    one = repository!(Path.join(root, "one"), "https://example.test/Example/one.git")
    File.mkdir_p!(Path.join(one, "mise-tasks"))
    file = Path.join(one, "mise-tasks/hello")
    File.write!(file, "#!/bin/sh\n#MISE description=\"Say hello\"\necho hello-from-file\n")
    File.chmod!(file, 0o755)

    File.write!(Path.join(one, "mise.toml"), """
    [tasks."checks:test"]
    description = "Run the tests"
    run = ["mix deps.get", "mix test"]
    """)

    git!(one, ["add", "."])
    commit!(one, "tasks")
    git!(one, ~w(update-ref refs/remotes/origin/main HEAD))
    # Not in the default branch, so not in the list.
    File.write!(Path.join(one, "mise.toml"), "[tasks.draft]\nrun = \"true\"\n")

    two = repository!(Path.join(root, "two"), "https://example.test/Example/two.git")
    git!(two, ~w(update-ref refs/remotes/origin/main HEAD))
    %{clones: %{"Example/one" => one, "Example/two" => two}}
  end

  test "K13-AC3 shows every task of every repository, and finds a part of the code", context do
    assert {:ok, "2 tasks in 1 of 2 repositories"} = Catalog.observe(context.clones)

    assert [%{tasks: [check, hello], commit: "" <> _}, %{tasks: [], error: nil}] = Catalog.all()
    assert %{"name" => "checks:test", "code" => "mix deps.get\nmix test"} = check
    assert %{"source" => "mise-tasks/hello", "description" => "Say hello"} = hello
    assert hello["code"] =~ "echo hello-from-file"

    {:ok, view, _} = live(context.conn, ~p"/repository-tasks")

    assert has_element?(
             view,
             "#repository-Example--one [data-task='checks:test'] pre",
             "mix test"
           )

    assert has_element?(view, "#repository-Example--two", "No tasks")

    view |> form("#search", q: "HELLO-from") |> render_change()
    assert has_element?(view, "[data-task=hello]")
    refute has_element?(view, "[data-task='checks:test']")
    refute has_element?(view, "#repository-Example--two")

    # A repository that is gone leaves the list.
    Catalog.observe(Map.delete(context.clones, "Example/one"))
    assert [%{repository: "Example/two"}] = Catalog.all()
  end
end
