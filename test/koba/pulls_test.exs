defmodule Koba.PullsTest do
  use Koba.DataCase, async: false

  import ExUnit.CaptureLog

  alias Koba.Pulls
  alias Koba.Tickets.Ticket

  defp ago(days),
    do: DateTime.utc_now(:second) |> DateTime.add(-days, :day) |> DateTime.to_iso8601()

  defp pull(repository, number, changes) do
    Map.merge(
      %{
        "number" => number,
        "title" => "Synthetic #{number}",
        "url" => "https://github.com/#{repository}/pull/#{number}",
        "draft" => false,
        "branch" => "feat/example",
        "base" => "main",
        "updated_at" => ago(1),
        "merged_at" => nil,
        "conflict" => false,
        "review" => nil,
        "checks" => "SUCCESS",
        "closes" => []
      },
      changes
    )
  end

  defp observe(pulls),
    do: Pulls.observe(Map.keys(pulls), fn name, _since -> {:ok, pulls[name]} end)

  defp of(number, repository, fields \\ []) do
    ticket = struct(Ticket, [number: number] ++ fields)
    Pulls.of(ticket, repository, Pulls.index())
  end

  test "K10-AC1 the branch, the title, and the link give the pull requests of a ticket" do
    observe(%{
      "example/app" => [
        pull("example/app", 1, %{"branch" => "fix/app-7-example"}),
        pull("example/app", 2, %{"branch" => "fix/app-70-other"}),
        pull("example/app", 3, %{"branch" => "old-9-moved"})
      ],
      "example/server" => [
        pull("example/server", 4, %{"title" => "APP-7: feat(api): synthetic"}),
        pull("example/server", 5, %{})
      ]
    })

    links = ["https://github.com/Example/server/pull/5", "https://github.com/example/gone/pull/6"]
    found = of("APP-7", "example/app", aliases: ["OLD-9"], links: links)

    assert Enum.map(found, &{&1.repository, &1.number, &1.state}) == [
             {"example/app", 3, :open},
             {"example/app", 1, :open},
             {"example/server", 5, :open},
             {"example/server", 4, :open},
             {"example/gone", 6, :not_found}
           ]
  end

  test "K10-AC2 a stuck pull request says why, and a draft is not stuck" do
    bad = %{"conflict" => true, "checks" => "FAILURE", "review" => "CHANGES_REQUESTED"}

    observe(%{
      "example/app" => [
        pull("example/app", 1, Map.put(bad, "branch", "app-1")),
        pull("example/app", 2, Map.merge(bad, %{"branch" => "app-2", "draft" => true})),
        pull("example/app", 3, %{"branch" => "app-3", "updated_at" => ago(20)})
      ]
    })

    reasons = ["conflict", "failed check", "changes requested"]
    assert [%{state: :stuck, reasons: ^reasons}] = of("APP-1", "example/app")
    assert [%{state: :draft, reasons: ^reasons}] = of("APP-2", "example/app")
    assert [%{state: :stuck, reasons: ["no update for 20 days"]}] = of("APP-3", "example/app")
  end

  test "K10-AC3 a GitHub number matches in its own repository only" do
    observe(%{
      "example/one" => [
        pull("example/one", 10, %{"branch" => "fix/GH-7-example"}),
        pull("example/one", 11, %{"closes" => ["Example/two#7"]}),
        pull("example/one", 12, %{"title" => "fix: synthetic (#7)"})
      ]
    })

    assert [12, 10] = Enum.map(of(7, "Example/one"), & &1.number)
    assert [11] = Enum.map(of(7, "example/two"), & &1.number)
  end

  test "K10-AC4 a merged pull request stays, one time" do
    open = pull("example/app", 1, %{"branch" => "app-1"})
    gone = pull("example/app", 2, %{"branch" => "app-1"})
    observe(%{"example/app" => [open, gone]})
    observe(%{"example/app" => [%{open | "merged_at" => ago(0)}]})
    # The next read has nothing new.
    observe(%{"example/app" => []})
    assert [%{number: 1, state: :merged, reasons: []}] = of("APP-1", "example/app")

    # Only the first read goes back 90 days.
    parent = self()

    Pulls.observe(
      ["example/app", "example/new"],
      &{:ok, tap([], fn _ -> send(parent, {&1, &2}) end)}
    )

    assert_received {"example/app", since}
    assert_in_delta DateTime.diff(DateTime.utc_now(), since, :hour), 1, 1
    assert_received {"example/new", since}
    assert DateTime.diff(DateTime.utc_now(), since, :day) == 90
  end

  test "K10-AC5 an error keeps the last pull requests" do
    observe(%{"example/app" => [pull("example/app", 1, %{"branch" => "app-1"})]})

    log =
      capture_log(fn -> Pulls.observe(["example/app"], fn _, _ -> {:error, {:http, 502}} end) end)

    assert log =~ "example/app"
    assert [%{number: 1}] = of("APP-1", "example/app")
  end

  test "K11 a clone without the branches of the server uses the names" do
    tickets = %{"example/app" => %{"flow" => [], "merged" => %{}}}
    Koba.Workspace.observe(fn -> %{repositories: [], tickets: tickets} end, fn -> {:ok, []} end)
    merged = %{"merged_at" => ago(0), "branch" => "app-1", "merge_commit" => "a", "head" => "b"}
    observe(%{"example/app" => [pull("example/app", 1, merged)]})
    assert [%{place: %{kind: :main, name: "main"}}] = of("APP-1", "example/app")
  end
end
