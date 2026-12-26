defmodule KobaWeb.TranscriptAccessTest do
  # Not async: a test changes the setting.
  use KobaWeb.ConnCase

  alias KobaWeb.TranscriptAccess

  @person [
    {"x-forwarded-for", "100.64.0.9"},
    {"x-forwarded-host", "computer.example.ts.net"},
    {"tailscale-user-login", "owner@example.test"}
  ]

  # The plugs of a session page, without a page.
  defp visit(conn, headers \\ [], host \\ "localhost") do
    Enum.reduce(headers, %{conn | host: host}, fn {name, value}, conn ->
      put_req_header(conn, name, value)
    end)
    |> bypass_through(KobaWeb.Router, :browser)
    |> get("/")
    |> TranscriptAccess.call([])
  end

  defp mount(conn),
    do: TranscriptAccess.on_mount(:default, %{}, get_session(conn), %Phoenix.LiveView.Socket{})

  defp permitted?(conn) do
    live? = match?({:cont, _}, mount(conn))
    assert live? == not conn.halted
    live?
  end

  defp setting(value) do
    before = Application.get_env(:koba, :transcript_access)
    Application.put_env(:koba, :transcript_access, value)
    on_exit(fn -> Application.put_env(:koba, :transcript_access, before) end)
  end

  test "K26-AC19 this computer can open the sessions", %{conn: conn} do
    for host <- ["localhost", "127.0.0.1", "::1", "[::1]"],
        do: assert(permitted?(visit(conn, [], host)))

    assert permitted?(visit(%{conn | remote_ip: {0, 0, 0, 0, 0, 0, 0, 1}}))
  end

  test "K26-AC19 a proxy, another address, and another host are refused", %{conn: conn} do
    for name <-
          ~w(forwarded x-forwarded-for x-forwarded-host x-forwarded-proto x-real-ip) ++
            ~w(tailscale-user-login tailscale-user-name tailscale-anything) do
      refute permitted?(visit(conn, [{name, "localhost"}])), name
    end

    refute permitted?(visit(conn, @person, "computer.example.ts.net"))
    refute permitted?(visit(conn, [hd(@person)], "computer.example.ts.net"))
    refute permitted?(visit(%{conn | remote_ip: {100, 64, 0, 9}}))

    for host <- ["evil.example", "localhost.evil.example", "computer.example.ts.net", ""],
        do: refute(permitted?(visit(conn, [], host)))
  end

  test "K26-AC19 a refused request gets a page that says why", %{conn: conn} do
    conn = visit(conn, @person, "computer.example.ts.net")
    page = conn |> html_response(403) |> LazyHTML.from_document()

    assert [_] = page |> LazyHTML.query("#sessions-refused h1") |> Enum.to_list()
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert {:halt, %{redirected: {:redirect, %{to: "/"}}}} = mount(conn)
  end

  test "K26-AC19 an old cookie without an origin is refused, and each request sets it again",
       %{conn: conn} do
    old = %{"may_act" => true}
    assert {:halt, _} = TranscriptAccess.on_mount(:default, %{}, old, %Phoenix.LiveView.Socket{})

    local = visit(conn)
    assert permitted?(local)
    refute permitted?(visit(recycle(local), @person, "computer.example.ts.net"))
  end

  test "K26-AC20 the setting person permits a person that Tailscale names", %{conn: conn} do
    setting("person")
    assert permitted?(visit(conn))
    assert permitted?(visit(conn, @person, "computer.example.ts.net"))

    refute permitted?(visit(conn, [hd(@person)], "computer.example.ts.net"))
    refute permitted?(visit(conn, @person, "evil.example"))
    refute permitted?(visit(conn, tl(@person), "computer.example.ts.net"))

    away = %{conn | remote_ip: {100, 64, 0, 9}}
    refute permitted?(visit(away, @person, "computer.example.ts.net"))
  end

  test "K26-AC20 another value works as local", %{conn: conn} do
    for value <- ["Person", "all", "", nil] do
      setting(value)
      assert permitted?(visit(conn))
      refute permitted?(visit(conn, @person, "computer.example.ts.net"))
    end
  end
end
