defmodule KobaWeb.Access do
  @moduledoc """
  Says if a visitor can start an agent. Koba has no sign-in, so it asks how the request came:
  directly on this computer, or through `tailscale serve`, which names the person. Another
  device of the tailnet has no name of a person. See `docs/specs/k17-agents.md`.
  """
  import Plug.Conn

  def init(options), do: options

  def call(conn, _options), do: put_session(conn, :may_act, may_act?(conn))

  defp may_act?(conn) do
    forwarded? = get_req_header(conn, "x-forwarded-for") != []
    person = conn |> get_req_header("tailscale-user-login") |> List.first("")

    cond do
      # A foreign name for this address could be the page of another person.
      forwarded? -> person != "" and String.ends_with?(conn.host, ".ts.net")
      true -> conn.host in ["127.0.0.1", "localhost", "::1"]
    end
  end
end
