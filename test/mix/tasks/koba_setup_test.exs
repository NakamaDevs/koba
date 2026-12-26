defmodule Mix.Tasks.Koba.SetupTest do
  # The shell of Mix is for all tests.
  use ExUnit.Case, async: false

  alias Koba.Config
  alias Koba.Setup.Draft
  alias Mix.Tasks.Koba.Setup

  @moduletag :tmp_dir

  setup %{tmp_dir: root} do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)

    path = Path.join(root, "koba.json")

    {:ok, config} =
      Config.normalize(%{
        "schema_version" => 1,
        "github_owners" => ["example"],
        "repositories" => [
          %{"repository" => "example/app", "default_branch" => "dev"},
          %{"repository" => "example/other"}
        ]
      })

    File.write!(path, Config.encode(config))

    found = %{
      repositories: [],
      github: [],
      projects: [],
      teams: [],
      workspace: nil,
      owners: ["example"],
      related: %{}
    }

    read = fn _ -> %{github: {:ok, ["Ready"]}, linear: {:ok, []}} end
    {:ok, draft} = Draft.new(config, found, "example/app", nil, read)
    %{draft: draft, path: path, source: {path, File.read(path)}}
  end

  defp say(words), do: for(word <- words, do: send(self(), {:mix_shell_input, :prompt, word}))

  defp output(all \\ "") do
    receive do
      {:mix_shell, _kind, [text]} -> output(all <> text <> "\n")
    after
      0 -> all
    end
  end

  test "K22-AC3 only yes writes the correction", context do
    say(["change default_branch trunk", "change color red", "help", "yes"])
    Setup.review(context.draft, context.source)
    text = output()

    assert text =~ "default branch  dev  (koba.json)"
    assert text =~ "default branch  trunk  (you, not saved yet)"
    assert text =~ "Koba does not know color"
    assert text =~ "ask WORDS"
    assert text =~ ~s(-       "default_branch": "dev")
    assert text =~ ~s(+       "default_branch": "trunk")

    {:ok, config} = Config.load(context.path)
    assert Config.default_branch(config, "example/app") == "trunk"

    assert Config.find(config, "example/other") ==
             Config.find(context.draft.config, "example/other")
  end

  test "K22-AC2 yes without a correction changes nothing", context do
    before = File.stat!(context.path)
    say(["yes"])
    Setup.review(context.draft, context.source)
    assert output() =~ "has these values already"
    assert File.stat!(context.path) == before
  end

  test "K22-AC5 K22-AC6 a proposal needs a yes, and then another yes", context do
    before = File.read!(context.path)

    ask = fn draft, "We use trunk" ->
      {:ok, new} = Draft.change(draft, "default_branch", "trunk")
      {:ok, new, "You use trunk.\e[2J", 0.1}
    end

    send(self(), {:mix_shell_input, :yes?, false})
    say(["ask We use trunk", ""])
    Setup.review(context.draft, context.source, ask: ask)
    text = output()
    assert text =~ ~s(+       "default_branch": "trunk")
    assert text =~ "Nothing changed."
    refute text =~ "\e"
    assert File.read!(context.path) == before

    # The answer to a proposal that did not come is not a yes.
    say(["ask x", "y", "no"])
    Setup.review(context.draft, context.source, ask: fn _, _ -> {:error, "It is not valid"} end)
    assert output() =~ "It is not valid"
    assert File.read!(context.path) == before

    send(self(), {:mix_shell_input, :yes?, true})
    say(["ask We use trunk", "yes"])
    Setup.review(context.draft, context.source, ask: ask)
    assert File.read!(context.path) =~ ~s("default_branch": "trunk")
  end

  test "K22-AC7 a dry run asks nothing and writes nothing", context do
    before = File.read!(context.path)
    Setup.review(context.draft, context.source, dry_run: true)
    assert output() =~ "Dry run"
    assert File.read!(context.path) == before
  end

  test "K22-AC8 a change of another program stays", context do
    other = File.read!(context.path) <> "\n"
    File.write!(context.path, other)
    say(["change default_branch trunk", "yes"])

    assert_raise Mix.Error, ~r/changed after this command read it/, fn ->
      Setup.review(context.draft, context.source)
    end

    assert File.read!(context.path) == other
  end
end
