defmodule Koba.ObserverTest do
  use Koba.DataCase, async: false

  alias Koba.Observer
  alias Koba.Tickets.Issue

  setup do
    start_supervised!(Koba.Jido)
    :ok
  end

  defp issue(number, body) do
    %Issue{
      number: number,
      title: "Synthetic #{number}",
      url: "https://example.test/issues/#{number}",
      created_at: ~U[2026-12-14 08:00:00Z],
      board_status: "In Progress",
      comments: [
        %{body: body, url: "https://example.test/c", created_at: ~U[2026-12-15 08:00:00Z]}
      ]
    }
  end

  defp reader(issues), do: fn _repository -> {:ok, %{issues: issues, tags: []}} end

  test "a read saves each ticket and the time" do
    read = reader([issue(1, "This waits for the owner."), issue(2, "Hello.")])
    assert :ok = Observer.observe("example/repo", read)

    assert %{last_good_read: %DateTime{}, tickets: [one, two]} = Observer.report("example/repo")
    assert one.finding.state == :waiting_answer
    assert one.title == "Synthetic 1"
    assert two.finding.state == :unknown
  end

  test "K1-AC7 an error keeps the last state and the last good time" do
    assert :ok = Observer.observe("example/repo", reader([issue(1, "This waits for the owner.")]))
    before = Observer.report("example/repo")

    assert {:error, {:http, 502}} =
             Observer.observe("example/repo", fn _ -> {:error, {:http, 502}} end)

    assert Observer.report("example/repo") == before
  end

  test "a closed issue leaves the report" do
    assert :ok = Observer.observe("example/repo", reader([issue(1, "a"), issue(2, "b")]))
    assert :ok = Observer.observe("example/repo", reader([issue(2, "b")]))
    assert [%{number: 2}] = Observer.report("example/repo").tickets
  end

  test "K7 a ticket can have a number from Linear" do
    linear = %{issue("APP-7", "a") | aliases: ["OLD-1"]}
    assert :ok = Observer.observe("example/repo", reader([issue(12, "b"), linear]))

    assert [%{number: 12}, %{number: "APP-7", aliases: ["OLD-1"]}] =
             Observer.report("example/repo").tickets

    assert {:ok, %{number: "APP-7"}} = Koba.Tickets.Store.fetch("example/repo", "APP-7")
    assert Observer.counts() == %{"example/repo" => %{github: 1, linear: 1}}
  end
end
