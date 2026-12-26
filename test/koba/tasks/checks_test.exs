defmodule Koba.Tasks.ChecksTest do
  use ExUnit.Case, async: true

  import Koba.GitFixture

  alias Koba.Tasks.Checks

  setup do
    root = Path.join(System.tmp_dir!(), "koba-checks-#{System.unique_integer([:positive])}")
    source = repository!(Path.join(root, "source"), "https://example.test/Example/app.git")
    on_exit(fn -> File.rm_rf!(root) end)
    %{source: source, options: [url: source, folder: Path.join(root, "copies")]}
  end

  defp tasks!(source, text) do
    File.write!(Path.join(source, "mise.toml"), text)
    git!(source, ["add", "mise.toml"])
    commit!(source, "add tasks")
  end

  test "K12-AC5 runs the checks in a copy, and only those of the repository", context do
    tasks!(context.source, """
    [tasks."verify:quick"]
    run = "echo quick"

    [tasks.verify]
    run = "echo made > made.txt; echo token=abcdefghijkl; exit 4"
    """)

    # This work is not committed, so it is not in the copy, and it stays as it is.
    File.write!(Path.join(context.source, "file.txt"), "work of the owner")
    since = DateTime.add(DateTime.utc_now(), -1, :day)

    result =
      Checks.run("Example/app", ~w(verify:quick verify not-there), since, & &1, context.options)

    assert [%{"name" => "verify:quick", "state" => "passed"}, failed] = result["results"]
    assert %{"name" => "verify", "state" => "failed", "status" => 4} = failed
    assert failed["output"] =~ "token=[removed]"
    refute failed["output"] =~ "abcdefghijkl"
    assert Enum.any?(result["commits"], &(&1 =~ "add tasks"))

    refute File.exists?(Path.join(context.source, "made.txt"))
    assert File.read!(Path.join(context.source, "file.txt")) == "work of the owner"

    # The next run gets the new commits and removes old files.
    tasks!(context.source, "[tasks.verify]\nrun = \"test ! -e made.txt\"\n")

    assert %{"results" => [%{"state" => "passed"}]} =
             Checks.run("Example/app", ["verify"], since, & &1, context.options)
  end

  test "K12-AC5 gets the packages of the copy before a check", context do
    File.write!(Path.join(context.source, "mix.exs"), """
    defmodule Synthetic.MixProject do
      use Mix.Project
      def project, do: [app: :synthetic, version: "0.1.0", deps: [], aliases: aliases()]
      defp aliases, do: ["deps.get": fn _ -> File.write!("got.txt", "yes") end]
    end
    """)

    File.write!(Path.join(context.source, ".gitignore"), "got.txt\n")
    git!(context.source, ["add", "mix.exs", ".gitignore"])
    tasks!(context.source, "[tasks.verify]\nrun = \"cat got.txt\"\n")

    assert %{"results" => [%{"state" => "passed"}]} =
             Checks.run("Example/app", ["verify"], DateTime.utc_now(), & &1, context.options)
  end

  @contract """
  [tasks.checks]
  run = ["mise run checks:setup", "mise run checks:one", "mise run checks:two"]

  [tasks."checks:setup"]
  run = "SETUP"

  [tasks."checks:one"]
  run = "echo first; exit 3"

  [tasks."checks:two"]
  run = "echo second"
  """

  test "K13-AC1 runs each step that the repository defines", context do
    tasks!(context.source, String.replace(@contract, "SETUP", "true"))
    parent = self()
    progress = &send(parent, {:progress, Enum.map(&1["results"], fn step -> step["state"] end)})

    assert %{"results" => [setup, one, two]} =
             Checks.run("Example/app", ["checks"], DateTime.utc_now(), progress, context.options)

    assert %{"name" => "checks:setup", "state" => "passed"} = setup
    assert %{"state" => "failed", "code" => "echo first; exit 3", "output" => output} = one
    assert output =~ "first"
    assert %{"name" => "checks:two", "state" => "passed", "seconds" => _} = two
    assert_received {:progress, ["passed", "failed", "running"]}
  end

  test "K13-AC2 a failed setup skips the other steps", context do
    tasks!(context.source, String.replace(@contract, "SETUP", "false"))

    assert %{"results" => results} =
             Checks.run("Example/app", ["checks"], DateTime.utc_now(), & &1, context.options)

    assert ~w(failed skipped skipped) == Enum.map(results, & &1["state"])
  end

  test "a repository without the contract uses verify:quick, then verify" do
    task = &%{"name" => &1, "code" => "", "depends" => []}
    names = fn tasks -> ["checks"] |> Checks.steps(tasks) |> Enum.map(& &1["name"]) end
    assert names.([task.("verify"), task.("verify:quick")]) == ["verify:quick"]
    assert names.([task.("verify"), task.("test")]) == ["verify"]
    assert names.([task.("test")]) == []
  end

  test "a repository that Koba cannot get is an error", context do
    options = Keyword.put(context.options, :url, "/no/such/repository")

    assert %{"error" => "The copy failed" <> _} =
             Checks.run("Example/app", ["verify"], DateTime.utc_now(), & &1, options)
  end

  test "removes colors and keys from the output" do
    key = "ghp_" <> String.duplicate("a", 30)
    assert Checks.clean("\e[31mred\e[0m #{key}") == "red [removed]"
    assert Checks.clean("postgres://me:hidden@host/db") == "postgres://me:[removed]@host/db"
    assert Checks.clean("Authorization: Bearer abcdefghijk") == "Authorization: [removed]"
  end
end
