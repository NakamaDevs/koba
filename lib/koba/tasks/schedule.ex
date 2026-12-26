defmodule Koba.Tasks.Schedule do
  @moduledoc """
  The times of a daily or weekly task. A schedule is, for example,
  `%{"every" => "week", "on" => "monday", "at" => "09:00"}`, in the time of the computer.
  """

  @days ~w(monday tuesday wednesday thursday friday saturday sunday)

  def validate(%{"every" => "day", "at" => at} = schedule) when map_size(schedule) == 2,
    do: at(at)

  def validate(%{"every" => "week", "on" => day, "at" => at} = schedule)
      when map_size(schedule) == 3 and day in @days,
      do: at(at)

  def validate(_),
    do: {:error, ~s(needs "every": "day" and "at", or "every": "week", "on" a day, and "at")}

  @doc "The last time that is not after `now`, a local time."
  def last(schedule, now) do
    slot = slot(schedule, now)

    if NaiveDateTime.compare(slot, now) == :gt,
      do: NaiveDateTime.add(slot, -days(schedule), :day),
      else: slot
  end

  def next(schedule, now), do: schedule |> last(now) |> NaiveDateTime.add(days(schedule), :day)

  def days(%{"every" => "day"}), do: 1
  def days(%{"every" => "week"}), do: 7

  def text(%{"every" => "day", "at" => at}), do: "Every day at #{at}"

  def text(%{"every" => "week", "on" => day, "at" => at}),
    do: "Every #{String.capitalize(day)} at #{at}"

  @doc "Changes a local time to UTC. A time that a clock change skips is one hour later."
  def to_utc(local) do
    case :calendar.local_time_to_universal_time_dst(NaiveDateTime.to_erl(local)) do
      [] -> local |> NaiveDateTime.add(1, :hour) |> to_utc()
      [utc | _] -> utc |> NaiveDateTime.from_erl!() |> DateTime.from_naive!("Etc/UTC")
    end
  end

  def to_local(utc) do
    utc
    |> DateTime.to_naive()
    |> NaiveDateTime.to_erl()
    |> :calendar.universal_time_to_local_time()
    |> NaiveDateTime.from_erl!()
  end

  # The time in the day of `now`, or in its week.
  defp slot(schedule, now) do
    date = NaiveDateTime.to_date(now)

    date =
      case schedule do
        %{"on" => day} ->
          Date.add(Date.beginning_of_week(date), Enum.find_index(@days, &(&1 == day)))

        _ ->
          date
      end

    NaiveDateTime.new!(date, time!(schedule["at"]))
  end

  defp at(at) do
    if is_binary(at) and at =~ ~r/\A([01]\d|2[0-3]):[0-5]\d\z/,
      do: :ok,
      else: {:error, ~s("at" must be a time such as "09:00")}
  end

  defp time!(at), do: Time.from_iso8601!(at <> ":00")
end
