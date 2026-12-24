defmodule KobaWeb.PageController do
  use KobaWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
