defmodule Koba.Tasks.LanesTest do
  use ExUnit.Case, async: false

  alias Koba.Tasks.Lanes

  defp lanes!(options \\ []) do
    options =
      Keyword.merge([places: %{"checks" => 2, "network" => 2}, measure: fn -> 0 end], options)

    start_supervised!({Lanes, options})
  end

  # A process with a place, until it gets a message.
  defp work(lane, name) do
    parent = self()

    spawn(fn ->
      Lanes.run(lane, fn ->
        send(parent, {:began, name})

        receive do: (
                  :raise -> raise("synthetic")
                  :finish -> :ok
                )
      end)
    end)
  end

  defp lane(name), do: Enum.find(Lanes.status().lanes, &(&1.lane == name))

  @tag :capture_log
  test "K16-AC1 AC2 each lane has its places, and an error gives its place back" do
    lanes!()
    one = work("checks", 1)
    assert_receive {:began, 1}
    work("checks", 2)
    assert_receive {:began, 2}
    three = work("checks", 3)
    work("network", :quick)
    assert_receive {:began, :quick}
    refute_received {:began, 3}

    send(one, :raise)
    assert_receive {:began, 3}
    send(three, :finish)
    work({:copy, "a/b"}, :copy)
    assert_receive {:began, :copy}
    work({:copy, "a/b"}, :other)
    refute_receive {:began, :other}, 30
  end

  test "K16-AC3 a busy processor stops new checks only" do
    {:ok, percent} = Agent.start_link(fn -> 99 end)
    lanes!(measure: fn -> Agent.get(percent, & &1) end, every: 5)
    work("checks", :check)
    work("network", :quick)
    assert_receive {:began, :quick}
    refute_receive {:began, :check}, 30
    assert %{busy: 0, waiting: 1, places: 2} = lane("checks")
    Agent.update(percent, fn _ -> 50 end)
    assert_receive {:began, :check}
  end

  test "one check starts after a long wait, also with a busy processor" do
    lanes!(measure: fn -> 99 end, every: 5, patience: 20)
    work("checks", 1)
    assert_receive {:began, 1}
    work("checks", 2)
    refute_receive {:began, 2}, 60
  end

  test "works without the process, and measures the processor" do
    assert Lanes.run("checks", fn -> :value end) == :value
    assert Lanes.status() == nil
    assert Lanes.processor() in 0..100
  end
end
