defmodule Koba.Tasks.Watcher do
  @moduledoc "Looks at the runs each minute, and shows a notification for new warnings."
  use GenServer

  alias Koba.{Command, Tasks}
  alias Koba.Tasks.Watch

  @interval :timer.minutes(1)

  def start_link(_options), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    now = DateTime.utc_now()
    Process.send_after(self(), :look, @interval)
    {:ok, %{awake: now, last: now}}
  end

  @impl true
  def handle_info(:look, state) do
    Process.send_after(self(), :look, @interval)
    now = DateTime.utc_now()
    # A long time between two looks means that the computer was asleep.
    awake = if DateTime.diff(now, state.last) > 180, do: now, else: state.awake
    awake |> Watch.look(now) |> notify()
    {:noreply, %{awake: awake, last: now}}
  end

  @doc "One notification for all new warnings. `show` gets the title and the text."
  def notify(alerts, show \\ &tell/2)
  def notify([], _show), do: :ok

  def notify([first | others], show) do
    name = (Tasks.find(first.task_id) || %{"name" => first.task_id})["name"]
    more = if others == [], do: "", else: ". And #{length(others)} more"
    show.("Koba: #{name}", first.text <> more)
    :ok
  end

  @doc "Shows a notification, if the configuration does not turn them off."
  def tell(title, text) do
    case Application.get_env(:koba, :notify, true) do
      false -> :off
      true -> show(title, text)
      # A test looks at the text.
      show -> show.(title, text)
    end
  end

  # The text goes in as arguments, so it is never a part of the script.
  @script ~s|on run a\ndisplay notification (item 2 of a) with title (item 1 of a) sound name "Glass"\nend run|

  defp show(title, text) do
    if System.find_executable("osascript"),
      do: Command.run(["osascript", "-e", @script, "--", title, text], timeout: 10)
  end
end
