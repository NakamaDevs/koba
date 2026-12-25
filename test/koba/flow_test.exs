defmodule Koba.FlowTest do
  use ExUnit.Case, async: true

  alias Koba.{Config, Flow}

  @flow %{"branches" => ["integration/*", "dev", "main"], "production_tag" => "prod-*"}

  defp stages(flow \\ @flow), do: Flow.stages(%{Config.empty() | "flow" => flow}, "example/app")

  defp pull(number, from, to, day, changes \\ %{}) do
    Map.merge(
      %{
        "number" => number,
        "branch" => from,
        "base" => to,
        "merged_at" => "2026-12-#{day}T10:00:00Z",
        "merge_commit" => "sha#{number}",
        "head" => "head#{number}",
        "fork" => false
      },
      changes
    )
  end

  defp places(pulls, facts \\ %{}) do
    Map.new(Flow.places(pulls, stages(), facts), fn {n, place} ->
      {n, {place.kind, place.name}}
    end)
  end

  defp safe(pulls, facts),
    do: for({n, %{safe?: true}} <- Flow.places(pulls, stages(), facts), do: n) |> Enum.sort()

  test "K11-AC7 a repository without a flow has its default branch only" do
    assert [%{"name" => "main", "kind" => "main"}] = Flow.stages(Config.empty(), "example/app")
    assert [%{"name" => "trunk"}] = Flow.stages(Config.empty(), "example/app", "trunk")
  end

  test "the flow of a repository replaces the flow of the workspace" do
    entry = %{"repository" => "Example/App", "flow" => %{"branches" => ["main"]}}
    config = %{Config.empty() | "flow" => @flow, "repositories" => [entry]}
    assert [%{"name" => "main"}] = Flow.stages(config, "example/app")

    assert Enum.map(Flow.stages(config, "example/other"), & &1["kind"]) ==
             ~w(shared branch main production)
  end

  test "K11-AC1 follows the work through each next pull request" do
    first = pull(1, "feature/app-7", "integration/app-1", "10")
    assert places([first])[1] == {:shared, "integration/app-1"}

    dev = pull(2, "integration/app-1", "dev", "11")
    assert places([first, dev])[1] == {:branch, "dev"}

    # The same source branch also goes to main, in its own pull request.
    main = pull(3, "integration/app-1", "main", "12")

    assert places([first, dev, main]) == %{
             1 => {:main, "main"},
             2 => {:main, "main"},
             3 => {:main, "main"}
           }

    # Or dev goes to main.
    assert places([first, dev, pull(4, "dev", "main", "12")])[1] == {:main, "main"}
  end

  test "K11-AC4 work after the last merge of a branch did not go with it" do
    late = pull(1, "feature/app-7", "integration/app-1", "12")
    dev = pull(2, "integration/app-1", "dev", "11")
    assert places([late, dev])[1] == {:shared, "integration/app-1"}
  end

  test "a branch of a fork with the same name moves nothing, and a circle ends" do
    first = pull(1, "feature/app-7", "dev", "10")
    fork = pull(2, "dev", "main", "11", %{"fork" => true})
    assert places([first, fork])[1] == {:branch, "dev"}

    circle = [first, pull(3, "dev", "integration/x", "11"), pull(4, "integration/x", "dev", "12")]
    assert places(circle)[1] == {:branch, "dev"}
  end

  test "a branch that is no stage has its own name" do
    assert places([pull(1, "feature/a", "feature/b", "10")])[1] == {:other, "feature/b"}
  end

  test "K11-AC2 Git says what is in production" do
    first = pull(1, "feature/app-7", "dev", "10")
    main = pull(2, "dev", "main", "11")
    # A squash gives main a commit that the first pull request does not know.
    assert places([first, main], %{"merged" => %{"sha2" => "prod-*"}})[1] ==
             {:production, "prod-*"}

    assert places([first], %{"merged" => %{"sha1" => "prod-*"}})[1] == {:production, "prod-*"}
    # All commits of the pull request are there, also when its merge commit is not.
    assert places([first], %{"merged" => %{"head1" => "prod-*"}})[1] == {:production, "prod-*"}
  end

  test "K11-AC3 the slowest part decides, and a part at its last stage does not" do
    place = fn stages, base, merged ->
      [{1, place}] = Flow.places([pull(1, "x", base, "10")], stages, %{"merged" => merged})
      place
    end

    production = place.(stages(), "main", %{"sha1" => "prod-*"})
    dev = place.(stages(), "dev", %{})
    # This repository has no production tag, so main is its end.
    docs = place.(stages(%{"branches" => ["main"]}), "main", %{})

    assert Flow.slowest([production, dev, docs]) == dev
    assert Flow.slowest([production, docs]) == production
    assert Flow.slowest([docs]) == docs
    assert Flow.slowest([]) == nil
  end

  test "a pattern does not look like the name of a branch" do
    git = %{"merged" => %{"sha1" => "integration/*"}}
    [{1, place}] = Flow.places([pull(1, "a", "b", "10")], stages(), git)
    assert Flow.text(place) == "on a branch integration/*"
  end

  test "K11-AC8 a force-update of the target branch removes the work from it" do
    first = pull(1, "feature/app-7", "integration/app-1", "10")
    dev = pull(2, "integration/app-1", "dev", "11")

    assert places([first, dev], %{"gone" => [2]}) ==
             %{1 => {:shared, "integration/app-1"}, 2 => {:gone, "dev"}}

    # The branch went on without the work, and later to main.
    main = pull(3, "dev", "main", "12")
    assert places([dev, main], %{"gone" => [2], "lost" => ["2>3"]})[2] == {:gone, "dev"}
    # Main has it from before the force-update.
    assert places([dev, main], %{"gone" => [2]})[2] == {:main, "main"}

    [{2, place}] = Flow.places([dev], stages(), %{"gone" => [2]})
    assert Flow.text(place) == "no longer on dev"
  end

  test "K11-AC9 the clean-up needs Git for each part of the way" do
    first = pull(1, "feature/app-7", "integration/app-1", "10")
    dev = pull(2, "integration/app-1", "dev", "11")
    # The names say that it is on dev, but no clone shows it.
    assert safe([first, dev], %{}) == []
    git = %{"merged" => %{"sha1" => "integration/*", "sha2" => "dev"}}
    assert safe([first, dev], git) == [1, 2]
    # The clone does not have the last commit of the second pull request.
    assert safe([first, dev], Map.put(git, "unread", [2])) == [2]
    assert places([first, dev], Map.put(git, "unread", [2]))[1] == {:branch, "dev"}
    assert safe([first, dev], Map.put(git, "lost", ["1>2"])) == [2]
    assert safe([first], git) == []
  end
end
