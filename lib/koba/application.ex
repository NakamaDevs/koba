defmodule Koba.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      KobaWeb.Telemetry,
      Koba.Repo,
      {DNSCluster, query: Application.get_env(:koba, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Koba.PubSub},
      KobaWeb.Endpoint
    ]

    # Tests start their own instance, because each one needs a sandbox connection.
    children =
      if Application.get_env(:koba, :start_jido, true) do
        repository = Application.fetch_env!(:koba, :repository)
        List.insert_at(children, 2, Koba.Jido) ++ [{Koba.Observer.Poller, repository}]
      else
        children
      end

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Koba.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    KobaWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
