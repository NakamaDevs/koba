defmodule Koba.CleanupTest do
  use Koba.DataCase, async: false

  alias Koba.Cleanup

  defp item(number, changes \\ %{}) do
    Map.merge(
      %{
        "repository" => "example/repo",
        "number" => number,
        "branch" => "feat/GH-#{number}",
        "folder" => ".worktrees/GH-#{number}",
        "commits" => 0,
        "changes" => 0,
        "in_use" => false,
        "kb" => 1000,
        "build_kb" => 400
      },
      changes
    )
  end

  defp closed(numbers) do
    for n <- numbers,
        do: %{
          "repository" => "example/repo",
          "number" => n,
          "title" => "T#{n}",
          "url" => "u",
          "closed_at" => "2026-12-20T10:00:00Z"
        }
  end

  defp observe(items, numbers),
    do: Cleanup.observe(fn -> %{items: items, shared: []} end, fn -> {:ok, closed(numbers)} end)

  test "K5-AC1 only closed tickets with leftovers, the largest first" do
    :ok = observe([item(1), item(2, %{"kb" => 9000}), item(7), item(nil)], [1, 2, 3])
    report = Cleanup.report()

    assert Enum.map(report.tickets, & &1.number) == [2, 1]
    assert [%{repository: "example/repo", items: [%{"number" => nil}]}] = report.other
    assert report.closed == 3
    assert report.safe_kb == 10_000
  end

  test "K5-AC2 to K5-AC4 the verdict" do
    verdict = fn change ->
      :ok = observe([item(1), item(1, change)], [1])
      hd(Cleanup.report().tickets).verdict
    end

    assert verdict.(%{}) == {:safe, []}
    assert verdict.(%{"commits" => 2}) == {:check, ["2 commits not in main"]}

    assert verdict.(%{"commits" => 2, "bases" => ["dev", "main"]}) ==
             {:check, ["2 commits not in dev or main"]}

    assert verdict.(%{"changes" => 1}) == {:check, ["1 changed file"]}
    assert verdict.(%{"commits" => nil}) == {:check, ["Git gave no answer"]}
    assert verdict.(%{"changes" => nil}) == {:check, ["Git gave no answer"]}
    assert verdict.(%{"in_use" => nil}) == {:check, ["use is not known"]}

    assert verdict.(%{"in_use" => true, "changes" => 1}) ==
             {:in_use, ["a program runs in it", "1 changed file"]}
  end

  test "an error of GitHub keeps the last closed tickets" do
    :ok = observe([item(1)], [1])

    assert {:error, :down} =
             Cleanup.observe(fn -> %{items: [item(1)], shared: []} end, fn -> {:error, :down} end)

    assert [%{number: 1}] = Cleanup.report().tickets
  end

  test "there is an empty report before the first read" do
    assert %{tickets: [], shared: [], read_at: nil} = Cleanup.report()
  end

  test "K6-AC4 the same number in two repositories stays apart" do
    other = %{item(1) | "repository" => "example/two"}
    :ok = observe([item(1), other], [1])
    assert [%{repository: "example/repo", items: [_]}] = Cleanup.report().tickets
    assert Cleanup.report(["example/two"]).tickets == []
    assert [_] = Cleanup.report(["Example/Repo"]).tickets
  end
end
