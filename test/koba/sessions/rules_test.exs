defmodule Koba.Sessions.RulesTest do
  use ExUnit.Case, async: true

  alias Koba.Sessions.Rules

  test "K26-AC14 the first rule that fits gives the group of a message" do
    human = %{"origin" => %{"kind" => "human"}}
    command = "<command-message>example</command-message>"

    # Rule 1 wins over each later rule.
    assert Rules.message(Map.put(human, "isMeta", true), command) == :prompt

    for kind <- ~w(peer task-notification a-new-kind),
        do: assert(Rules.message(%{"origin" => %{"kind" => kind}}, "Hello") == :runtime)

    assert Rules.message(%{"isMeta" => true}, "Hello") == :runtime
    assert Rules.message(%{"isCompactSummary" => true}, "Hello") == :runtime

    for tag <-
          ~w(command-message command-name local-command-stdout local-command-caveat) ++
            ~w(bash-input bash-stdout task-notification system-reminder),
        do: assert(Rules.message(%{}, "\n<#{tag}>x</#{tag}>") == :runtime)

    assert Rules.message(%{}, "[Request interrupted by user for tool use]") == :runtime

    for text <- ["Hello", "<div> is wrong", "Why <system-reminder>?", ""],
        do: assert(Rules.message(%{"isMeta" => false, "origin" => nil}, text) == :prompt)
  end

  test "K26-AC14 each tool has one group" do
    for {name, group} <- [
          {"Write", :edits},
          {"Edit", :edits},
          {"NotebookEdit", :edits},
          {"Bash", :bash},
          {"Read", :read},
          {"Skill", :skills},
          {"mcp__example__read", :other},
          {"BashOutput", :other},
          {"Agent", :subagent},
          {"Task", :subagent}
        ],
        do: assert(Rules.group(name) == group)
  end

  test "K26-AC14 Entire is a program or a skill" do
    for command <- [
          "entire status",
          "cd app && entire status",
          "A=1 B=2 /opt/bin/entire explain",
          "x=$(entire status)",
          "git log\nentire"
        ],
        do: assert(Rules.entire?("Bash", %{"command" => command}), command)

    for command <- [
          "git log --grep entire",
          "entirely",
          "ls .entire/settings.json",
          "cat entire/file",
          "echo the entire file",
          "./entire.sh"
        ],
        do: refute(Rules.entire?("Bash", %{"command" => command}), command)

    assert Rules.entire?("Skill", %{"skill" => "Entire:search"})
    refute Rules.entire?("Skill", %{"skill" => "commit"})
    refute Rules.entire?("Read", %{"file_path" => "entire"})
    refute Rules.entire?("Bash", %{"command" => ["entire"]})
    refute Rules.entire?("Bash", nil)
  end

  test "K26-AC3 a title is one line with at most 120 characters" do
    assert Rules.title("  Make\n\tthe \0 example ") == "Make the example"
    assert Rules.title(String.duplicate("é", 200)) == String.duplicate("é", 120)

    assert Rules.title("a" <> String.duplicate("\u0301", 1000)) |> String.codepoints() |> length() ==
             120

    assert Rules.title(" \n ") == nil
  end
end
