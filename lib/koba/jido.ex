defmodule Koba.Jido do
  @moduledoc "The Jido instance. PostgreSQL holds the state of every ticket agent."
  use Jido,
    otp_app: :koba,
    namespace: "koba/tickets",
    persistence: {Jido.Persistence.Ecto, repo: Koba.Repo}
end
