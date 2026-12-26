defmodule KobaWeb.Access do
  @moduledoc """
  Says if a visitor can start an agent. Koba has no sign-in, so it asks how the request came:
  directly on this computer, or through `tailscale serve`, which names the person. Another
  device of the tailnet has no name of a person. See `docs/specs/k17-agents.md`.

  It also keeps the origin of the request for `KobaWeb.TranscriptAccess`, with stricter rules:
  `local`, `person`, or `other`.
  """
  import Plug.Conn

  def init(options), do: options

  def call(conn, _options) do
    conn
    |> put_session(:may_act, may_act?(conn))
    |> put_session(:origin, origin(conn))
  end

  defp origin(conn) do
    loopback? = conn.remote_ip in [{127, 0, 0, 1}, {0, 0, 0, 0, 0, 0, 0, 1}]
    proxy? = Enum.any?(conn.req_headers, fn {name, _value} -> proxy?(name) end)
    person = conn |> get_req_header("tailscale-user-login") |> List.first("")

    cond do
      not loopback? -> "other"
      not proxy? and conn.host in ["127.0.0.1", "localhost", "::1", "[::1]"] -> "local"
      # Tailscale removes these headers from a request before it adds its own.
      person != "" and may_act?(conn) and forwarded?(conn) -> "person"
      true -> "other"
    end
  end

  defp proxy?(name),
    do:
      name in ["forwarded", "x-real-ip"] or
        String.starts_with?(name, ["x-forwarded-", "tailscale-"])

  defp forwarded?(conn), do: get_req_header(conn, "x-forwarded-for") != []

  defp may_act?(conn) do
    person = conn |> get_req_header("tailscale-user-login") |> List.first("")

    cond do
      # A foreign name for this address could be the page of another person.
      forwarded?(conn) -> person != "" and String.ends_with?(conn.host, ".ts.net")
      true -> conn.host in ["127.0.0.1", "localhost", "::1"]
    end
  end
end
