defmodule KobaWeb.Router do
  use KobaWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {KobaWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug KobaWeb.Access
  end

  pipeline :transcripts do
    plug KobaWeb.TranscriptAccess
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", KobaWeb do
    pipe_through :browser

    live_session :default, on_mount: KobaWeb.WorkHook do
      live "/", HomeLive
      live "/repositories", RepositoriesLive
      live "/map", MapLive
      live "/tasks", TasksLive
      live "/tasks/:id", TaskLive
      live "/repository-tasks", RepositoryTasksLive
      live "/tickets", TicketsLive
      live "/tickets/:owner/:name/:number", TicketLive
      live "/plan", PlanLive
      live "/agents", AgentsLive
      live "/steps", StepsLive
    end
  end

  # A group of its own, so that a link from another page makes a full request, and the plug checks it.
  scope "/", KobaWeb do
    pipe_through [:browser, :transcripts]

    live_session :transcripts, on_mount: [KobaWeb.TranscriptAccess, KobaWeb.WorkHook] do
      live "/sessions", SessionsLive
      live "/sessions/:id", SessionLive
    end

    get "/sessions/:id/transcript", TranscriptController, :show
  end

  scope "/hooks", KobaWeb do
    pipe_through :api

    post "/agents/:id", AgentHookController, :news
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:koba, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: KobaWeb.Telemetry
    end
  end
end
