defmodule Koba.Tasks.ScheduleTest do
  use ExUnit.Case, async: true

  alias Koba.Tasks.Schedule

  @daily %{"every" => "day", "at" => "09:00"}
  @weekly %{"every" => "week", "on" => "monday", "at" => "10:30"}

  test "K12-AC4 the last and the next time of a day" do
    assert Schedule.last(@daily, ~N[2026-12-26 08:59:59]) == ~N[2026-12-25 09:00:00]
    assert Schedule.last(@daily, ~N[2026-12-26 09:00:00]) == ~N[2026-12-26 09:00:00]
    assert Schedule.next(@daily, ~N[2026-12-26 09:00:00]) == ~N[2026-12-27 09:00:00]
  end

  # 2026-12-28 is a Monday.
  test "K12-AC4 the last and the next time of a week" do
    assert Schedule.last(@weekly, ~N[2026-12-28 10:29:00]) == ~N[2026-12-21 10:30:00]
    assert Schedule.last(@weekly, ~N[2027-01-01 00:00:00]) == ~N[2026-12-28 10:30:00]
    assert Schedule.next(@weekly, ~N[2027-01-01 00:00:00]) == ~N[2027-01-04 10:30:00]
  end

  test "a local time and UTC go both ways" do
    local = ~N[2026-12-26 09:00:00]
    assert local |> Schedule.to_utc() |> Schedule.to_local() == local
  end

  test "refuses a schedule that it does not know" do
    assert :ok = Schedule.validate(@daily)
    assert :ok = Schedule.validate(@weekly)

    for bad <- [
          nil,
          %{"every" => "day"},
          %{"every" => "day", "at" => "9:00"},
          %{"every" => "day", "at" => "24:00"},
          %{"every" => "week", "at" => "09:00"},
          %{"every" => "week", "on" => "someday", "at" => "09:00"},
          Map.put(@daily, "on", "monday")
        ],
        do: assert({:error, _} = Schedule.validate(bad))
  end
end
