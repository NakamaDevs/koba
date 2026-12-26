defmodule KobaWeb.AgentHookControllerTest do
  use KobaWeb.ConnCase, async: false

  import Koba.AgentFixture

  alias Koba.Work

  setup do
    root = agents!()

    ticket = %{
      repository: "example/repo",
      number: 7,
      title: "Search",
      url: "https://example.test/7",
      work: [],
      parts: [],
      step: nil
    }

    {:ok, run} = Work.start(ticket, %{"place" => "rex"})
    run = look_for(run.id, &(&1.state == "waits"))
    %{root: root, run: run, folder: Path.join(root, "home/.koba/runs/#{run.id}")}
  end

  defp write(folder, text) do
    line = Jason.encode!(%{at: System.os_time(:second), event: "Stop", text: text})
    File.write!(Path.join(folder, "events.jsonl"), line <> "\n", [:append])
  end

  test "K17-AC10 Koba reads a line at once after the request", context do
    Work.subscribe()
    write(context.folder, "It is done")
    assert context.conn |> post("/hooks/agents/#{context.run.id}") |> response(204)
    # No look of the timer is necessary.
    wait_for(context.run.id, &(&1.message == "It is done"))
  end

  test "K17-AC10 another computer and a wrong ID get nothing", context do
    path = "/hooks/agents/#{context.run.id}"
    assert %{context.conn | remote_ip: {10, 0, 0, 1}} |> post(path) |> response(404)

    assert context.conn
           |> put_req_header("x-forwarded-for", "100.64.0.1")
           |> post(path)
           |> response(404)

    assert context.conn |> post("/hooks/agents/no") |> response(404)
  end

  test "K17-AC10 the hook asks Koba, and works without Koba", context do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listen)
    assert File.read!(Path.join(context.folder, "koba")) == "4002 #{context.run.id}\n"
    File.write!(Path.join(context.folder, "koba"), "#{port} #{context.run.id}\n")
    step = Path.join(context.folder, "step")

    task = Task.async(fn -> Koba.Command.run([step, "7", "Write it"]) end)
    {:ok, socket} = :gen_tcp.accept(listen, 5_000)
    {:ok, request} = :gen_tcp.recv(socket, 0, 5_000)
    assert request =~ "POST /hooks/agents/#{context.run.id} HTTP/1.1\r\n"
    refute request =~ "Write it"
    assert {"", 0} = Task.await(task)

    :gen_tcp.close(listen)
    assert {"", 0} = Koba.Command.run([step, "8", "Commit it"])
    assert read(context.folder, "events.jsonl") =~ "Commit it"
  end
end
