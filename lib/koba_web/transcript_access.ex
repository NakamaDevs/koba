defmodule KobaWeb.TranscriptAccess do
  @moduledoc """
  Refuses the agent sessions to a request that did not come from this computer. The setting
  `KOBA_TRANSCRIPT_ACCESS` can also permit a person that Tailscale names. See decisions 1 to 4
  in `docs/specs/k26-sessions.md`.

  Use it as a plug after `KobaWeb.Access`, and as `on_mount` for the live connection. A session
  without an origin is refused.
  """
  use KobaWeb, :verified_routes

  import Plug.Conn

  def init(options), do: options

  def call(conn, _options) do
    if allowed?(get_session(conn, :origin)) do
      conn
    else
      conn
      |> put_status(:forbidden)
      |> put_resp_header("cache-control", "no-store")
      |> Phoenix.Controller.put_view(html: KobaWeb.TranscriptAccessHTML)
      |> Phoenix.Controller.render(:refused, page_title: "Sessions")
      |> halt()
    end
  end

  def on_mount(:default, _params, session, socket) do
    if allowed?(session["origin"]),
      do: {:cont, socket},
      # Not the same page: without cookies, the browser would load it again and again.
      else: {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/")}
  end

  defp allowed?("local"), do: true
  defp allowed?("person"), do: Application.get_env(:koba, :transcript_access) == "person"
  defp allowed?(_origin), do: false
end
