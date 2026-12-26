defmodule Koba.Tasks.WriterPlaceTest do
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.{Tasks, Work}
  alias Koba.Tasks.{Trace, Writer}

  setup do
    root = agents!()
    run = Tasks.open("daily", "manual", nil)
    Trace.attach(run)
    %{root: root, run: run}
  end

  defp write,
    do: Writer.write("claude-opus-5-6", "Be short", %{project: "Atode", tickets: ["Één"]})

  defp attributes(run) do
    [{_, span}] = Trace.tree(run.id)
    span.attributes
  end

  test "K20-AC2 a report in a Rex session", %{root: root, run: run} do
    :ok = Work.save_setting(place: "rex")
    assert write() == {:ok, "All good"}
    assert read(root, "rex.log") =~ ~r/^new review-atode --interactive --json -- perl /m
    assert %{"input tokens" => 10, "output tokens" => 5, "cost in USD" => 0.1} = attributes(run)
    assert read(root, "report.prompt") =~ "Één"
  end

  test "K20-AC12 a headless report", %{root: root, run: run} do
    # Without a session, the program comes from the PATH of Koba.
    path = System.get_env("PATH")
    System.put_env("PATH", Path.join(root, "bin") <> ":" <> path)
    on_exit(fn -> System.put_env("PATH", path) end)

    assert write() == {:ok, "All good"}
    assert %{"input tokens" => 10} = attributes(run)
    refute File.exists?(Path.join(root, "rex.log"))
    refute read(root, "report.args") =~ "stream-json"
  end
end
