defmodule Koba.Repo do
  use Ecto.Repo,
    otp_app: :koba,
    adapter: Ecto.Adapters.Postgres
end
