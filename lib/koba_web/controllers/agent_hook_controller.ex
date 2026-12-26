defmodule KobaWeb.AgentHookController do
  @moduledoc """
  A hook of an agent says here that it wrote a line. The request has only the ID of the run, and
  Koba reads the file by itself, so a false request changes nothing. Only this computer can ask.
  """
  use KobaWeb, :controller

  def news(conn, %{"id" => id}) do
    with true <- conn.remote_ip in [{127, 0, 0, 1}, {0, 0, 0, 0, 0, 0, 0, 1}],
         [] <- get_req_header(conn, "x-forwarded-for"),
         {:ok, id} <- Ecto.UUID.cast(id) do
      Koba.Work.Server.news(id)
      send_resp(conn, 204, "")
    else
      _ -> send_resp(conn, 404, "")
    end
  end
end
