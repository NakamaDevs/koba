defmodule KobaWeb.TranscriptController do
  @moduledoc """
  The raw transcript of a session as a file. Koba reads all of it before it sends the first byte, so
  an error cannot give a file that looks complete. See decision 28 in `docs/specs/k26-sessions.md`.
  """
  use KobaWeb, :controller

  alias Koba.Sessions
  alias Koba.Sessions.Transcript

  def show(conn, %{"id" => id}) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    with %{} = session <- Sessions.get(id),
         folder = Sessions.folder(session),
         {:ok, {_format, objects}} <- Sessions.source(session, folder),
         {:ok, raw} <- Transcript.read(folder, objects, [], &[&2 | &1]) do
      conn
      |> put_resp_content_type("application/x-ndjson")
      # The name has no title and no ID of the session.
      |> put_resp_header(
        "content-disposition",
        ~s(attachment; filename="session-#{session.id}.jsonl")
      )
      |> send_resp(200, raw)
    else
      _ -> conn |> put_status(:not_found) |> text("Koba cannot read this transcript.")
    end
  end
end
