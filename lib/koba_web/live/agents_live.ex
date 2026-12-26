defmodule KobaWeb.AgentsLive do
  @moduledoc "The agents, their default place, and the Rex servers."
  use KobaWeb, :live_view

  alias Koba.Work

  @impl true
  def mount(_params, _session, socket) do
    socket =
      assign(socket, page_title: "Agents", last_runs: Work.last(), setting: Work.setting())

    {:ok, if(connected?(socket), do: KobaWeb.WorkHook.load_servers(socket), else: socket)}
  end

  @impl true
  def handle_event(_event, _params, %{assigns: %{work: %{allowed?: false}}} = socket),
    do: {:noreply, put_flash(socket, :error, "Koba does not know you, so it changes nothing")}

  def handle_event("save", %{"setting" => params}, socket) do
    folders =
      for {label, folder} <- params["folders"] || %{},
          folder = String.trim(folder),
          folder != "",
          into: %{},
          do: {label, folder}

    server = if params["server"] in [nil, ""], do: nil, else: params["server"]

    if params["place"] in ~w(headless rex) do
      # A server that does not answer now keeps its folder.
      folders =
        Map.merge(
          Map.drop(socket.assigns.setting.folders, Map.keys(params["folders"] || %{})),
          folders
        )

      :ok = Work.save_setting(place: params["place"], server: server, folders: folders)
      {:noreply, socket |> assign(setting: Work.setting()) |> put_flash(:info, "Saved")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("start-server", _params, socket) do
    socket =
      case Work.start_server() do
        {:ok, text} ->
          put_flash(socket, :info, "The Rex server runs. #{String.slice(text, 0, 300)}")

        {:error, message} ->
          put_flash(socket, :error, message)
      end

    {:noreply, KobaWeb.WorkHook.load_servers(socket)}
  end

  # Only the agent that asks has the line, and not an earlier one of the same ticket.
  defp asking(work, run) do
    asking = Work.of(work.asking, run)
    if asking && asking.run.id == run.id, do: asking
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div class="flex flex-wrap items-start justify-between gap-4">
        <div>
          <h1 class="text-2xl font-semibold tracking-tight">Agents</h1>
          <p class="text-sm text-muted-foreground">
            Start one from a ticket, or from a list of tickets.
          </p>
        </div>
        <.link navigate={~p"/steps"} class={button_variant(%{variant: "outline", size: "sm"})}>
          <.lucide name="lucide-list-checks" class="mr-2" /> Instructions of the steps
        </.link>
      </div>

      <.card id="agents">
        <.card_header>
          <.card_title class="text-lg">Last agents ({length(@last_runs)})</.card_title>
          <.card_description :if={@last_runs == []}>
            No agent worked on a ticket yet.
          </.card_description>
        </.card_header>
        <.card_content :if={@last_runs != []}>
          <ul class="divide-y">
            <li
              :for={run <- @last_runs}
              data-run={run.id}
              class="flex flex-wrap items-start justify-between gap-4 py-4 first:pt-0 last:pb-0"
            >
              <div class="min-w-0 flex-1 basis-64 space-y-1">
                <.repository_name repository={run.repository} />
                <p>
                  <.link
                    navigate={"/tickets/#{run.repository}/#{run.number}"}
                    class="font-medium underline-offset-4 hover:underline"
                  >
                    {if run.number =~ "-", do: run.number, else: "#" <> run.number} {run.title}
                  </.link>
                </p>
                <.question_line asking={asking(@work, run)} />
                <p
                  :if={run.message && !asking(@work, run)}
                  class="line-clamp-2 text-sm text-muted-foreground"
                >
                  {KobaWeb.Markdown.plain(run.message)}
                </p>
              </div>
              <div class="space-y-1 text-sm">
                <.work_state run={run} asking={asking(@work, run)} />
                <p :if={run.step} class="text-muted-foreground">
                  Step {run.step} of 20: {step_name(run.step)}
                </p>
                <p class="text-xs text-muted-foreground">
                  {if run.place == "rex",
                    do: "Rex, #{run.server || "this computer"}",
                    else: "Headless"}, {local_time(run.started_at)}
                </p>
              </div>
            </li>
          </ul>
        </.card_content>
      </.card>

      <.card id="places">
        <.card_header>
          <.card_title class="text-lg">Where an agent works</.card_title>
          <.card_description>
            This is the default of the form. You can select another place for each agent. The default
            place is also for plans and for the reports of reviews. Their Rex sessions are always on
            this computer, and each one closes when its model ends.
          </.card_description>
        </.card_header>
        <.card_content>
          <form id="places-form" phx-submit="save" class="space-y-4">
            <label class="flex items-center gap-2 text-sm">
              <input
                type="radio"
                name="setting[place]"
                value="headless"
                checked={@setting.place == "headless"}
              /> Headless on this computer
            </label>
            <label class="flex items-center gap-2 text-sm">
              <input type="radio" name="setting[place]" value="rex" checked={@setting.place == "rex"} />
              A session on a Rex server
            </label>

            <.table>
              <.table_header>
                <.table_row>
                  <.table_head>Default</.table_head>
                  <.table_head>Rex server</.table_head>
                  <.table_head>State</.table_head>
                  <.table_head>Folder of the repositories</.table_head>
                </.table_row>
              </.table_header>
              <.table_body>
                <.table_row :for={server <- @work.servers || []} data-server={server.label || "local"}>
                  <.table_cell>
                    <input
                      type="radio"
                      name="setting[server]"
                      value={server.label || ""}
                      checked={@setting.server == server.label}
                      aria-label={"Use #{server.label || "this computer"} as the default"}
                    />
                  </.table_cell>
                  <.table_cell>
                    <p class="font-medium">{server.label || "This computer"}</p>
                    <p :if={server.address} class="text-xs break-all text-muted-foreground">
                      {server.address}
                    </p>
                    <p :if={!server.label && server.reachable? && !server.address} class="text-xs">
                      It is not on your tailnet.
                    </p>
                  </.table_cell>
                  <.table_cell class="whitespace-nowrap">
                    <span :if={server.reachable?} class="text-emerald-700 dark:text-emerald-400">
                      answers
                    </span>
                    <span :if={!server.reachable?} class="text-red-700 dark:text-red-400">no answer</span>
                    <.button
                      :if={!server.label && !(server.reachable? && server.address)}
                      type="button"
                      variant="outline"
                      size="sm"
                      phx-click="start-server"
                      phx-disable-with="Starting…"
                    >
                      Start it on the tailnet
                    </.button>
                  </.table_cell>
                  <.table_cell>
                    <code :if={!server.label} class="text-xs">
                      {Application.fetch_env!(:koba, :workspace)}
                    </code>
                    <.input
                      :if={server.label}
                      type="text"
                      name={"setting[folders][#{server.label}]"}
                      value={@setting.folders[server.label]}
                      placeholder="~/Developer/projects"
                      aria-label={"Folder of the repositories on #{server.label}"}
                    />
                  </.table_cell>
                </.table_row>
              </.table_body>
            </.table>
            <p :if={!@work.servers} class="text-sm">Koba looks for the servers…</p>
            <p class="text-xs text-muted-foreground">
              The servers come from <code>rex hosts</code>. On another computer, the clones need the same
              names below this folder, and Claude Code must be signed in there.
            </p>
            <.button :if={@work.allowed?} type="submit" size="sm">Save</.button>
          </form>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
