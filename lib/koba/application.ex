defmodule Koba.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # Tests start their own Jido instance, because each one needs a sandbox connection.
    children = children(Application.get_env(:koba, :start_jido, true))

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Koba.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @doc "The processes in start order. Jido reads its agents through the repo."
  def children(start_jido?) do
    [KobaWeb.Telemetry, TwMerge.Cache, Koba.Repo] ++
      if(start_jido?, do: [Koba.Jido], else: []) ++
      [
        {DNSCluster, query: Application.get_env(:koba, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Koba.PubSub},
        KobaWeb.Endpoint
      ] ++
      if(start_jido?,
        do: [
          # A review can be due at once, and its model needs this process.
          {Task.Supervisor, name: Koba.Work.Programs},
          Koba.Tasks.Supervisor,
          Koba.Tasks.Watcher,
          Koba.Work.Server,
          Koba.Observer.Poller,
          Koba.Cleanup.Poller,
          Koba.Pulls.Poller,
          Koba.Tasks.CatalogPoller,
          Koba.Sessions.Readers,
          Koba.Sessions.Poller,
          Koba.Workspace.Poller
        ],
        else: []
      )
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    KobaWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
