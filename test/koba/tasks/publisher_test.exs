defmodule Koba.Tasks.PublisherTest do
  use ExUnit.Case, async: true

  alias Koba.Tasks.Publisher

  @config %{
    "discord" => %{
      "url" => "https://oshaberi.example.com",
      "guild" => "12345",
      "threads" => %{"One" => "67890"}
    }
  }

  @destination %{"name" => "thread:1", "thread_id" => "67890", "delivery_enabled" => true}

  defp publish(destination, statuses, name \\ "One", more \\ []) do
    parent = self()
    {:ok, left} = Agent.start_link(fn -> statuses end)

    plug = fn conn ->
      case {conn.method, conn.request_path} do
        {"GET", "/v1/destinations"} ->
          Req.Test.json(conn, %{destinations: [destination]})

        {"POST", "/v1/messages"} ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)

          send(
            parent,
            {:sent, Jason.decode!(body), Plug.Conn.get_req_header(conn, "authorization")}
          )

          conn |> Plug.Conn.put_status(202) |> Req.Test.json(%{id: "m1", status: "queued"})

        {"GET", "/v1/messages/m1"} ->
          status = Agent.get_and_update(left, fn [s | rest] -> {s, rest ++ [s]} end)
          Req.Test.json(conn, %{id: "m1", status: status, error_code: "rejected"})
      end
    end

    item = %{name: name, report: "All is good"}
    options = [token: "secret", wait: 0, req: [plug: plug]] ++ more
    Publisher.publish(@config, 7, "Daily", item, options)
  end

  test "K15-AC3 is done only after the delivery" do
    assert {:ok, "https://discord.com/channels/12345/67890"} =
             publish(@destination, ~w(queued uncertain delivered))

    assert_received {:sent, body, ["Bearer secret"]}
    assert %{"destination" => "thread:1", "content" => "**Daily: One**\nAll is good"} = body
    assert body["idempotency_key"] =~ ~r/\Akoba-7-[0-9a-f]{24}\z/
  end

  test "K15-AC4 sends nothing without a thread that Oshaberi has" do
    assert {:error, "This project has no thread" <> _} = publish(@destination, [], "Two")

    assert {:error, "Oshaberi has no destination" <> _} =
             publish(%{@destination | "thread_id" => "1"}, [])

    assert {:error, "The delivery is off" <> _} =
             publish(%{@destination | "delivery_enabled" => false}, [])

    refute_received {:sent, _, _}
  end

  test "K15-AC5 says when the delivery is not certain or failed" do
    assert {:error, "It is not certain" <> _} = publish(@destination, ["uncertain"])
    assert {:error, "Discord did not accept" <> _} = publish(@destination, ["failed"])
  end

  test "K16-AC7 a dry run finds the same problems and sends nothing" do
    assert {:dry, "**Daily: One**\nAll is good"} = publish(@destination, [], "One", dry?: true)
    off = %{@destination | "delivery_enabled" => false}
    assert {:error, "The delivery is off" <> _} = publish(off, [], "One", dry?: true)
    refute_received {:sent, _, _}
  end

  test "a long report fits in one message" do
    assert "Daily" |> Publisher.text("One", String.duplicate("a", 5000)) |> String.length() ==
             2000
  end

  test "koba.json: the address and the threads" do
    file = Map.put(@config, "schema_version", 1)
    assert {:ok, config} = Koba.Config.normalize(file)
    assert Koba.Config.encode(config) =~ ~s("guild": "12345")

    assert {:error, "discord.url" <> _} =
             Koba.Config.normalize(put_in(file["discord"]["url"], "http://a.b"))

    assert {:error, "discord:" <> _} = Koba.Config.normalize(put_in(file["discord"]["guild"], 5))
  end
end
