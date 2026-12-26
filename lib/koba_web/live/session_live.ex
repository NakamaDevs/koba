defmodule KobaWeb.SessionLive do
  @moduledoc """
  One agent session: its prompts, responses, tool calls, subagents, and checkpoints. The text comes
  from a `Koba.Sessions.Reader`, and this process keeps only the numbers of the entries on the page.
  See `docs/specs/k26-sessions.md`.
  """
  use KobaWeb, :live_view

  import KobaWeb.SessionComponents

  alias Koba.{Sessions, Workspace}
  alias Koba.Sessions.{Filters, Reader, Readers}
  alias Koba.Tickets.Store
  alias KobaWeb.Refresh

  # The browser has at most this many entries.
  @most 150

  @labels [
    {"prompts", "Prompts"},
    {"responses", "Responses"},
    {"steps", "Intermediate steps"},
    {"checkpoints", "Checkpoints"},
    {"subagents", "Subagents"},
    {"runtime", "Runtime messages"}
  ]
  @tools [
    {"edits", "File edits"},
    {"bash", "Bash"},
    {"read", "Read"},
    {"skills", "Skills"},
    {"other", "Other"}
  ]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Sessions.get(id) do
      nil ->
        {:ok,
         socket |> put_flash(:error, "Session not found") |> push_navigate(to: ~p"/sessions")}

      session ->
        if connected?(socket), do: Sessions.subscribe()

        {:ok,
         socket
         # The history of a browser can go to other devices, so it does not get the title.
         |> assign(page_title: "Session", labels: @labels, tools: @tools)
         |> assign(session: session, names: Filters.default(), expand?: false)
         |> assign(reader: nil, monitor: nil)
         |> stream_configure(:entries, dom_id: &"entry-#{&1.n}")
         |> stream(:entries, [])
         |> clear(:loading)
         |> then(&if(connected?(socket), do: open(&1), else: &1))}
    end
  end

  defp clear(socket, state) do
    assign(socket,
      state: state,
      about: nil,
      links: %{},
      newer?: false,
      window: [],
      earlier: 0,
      later: 0,
      subagents: %{}
    )
  end

  defp open(socket) do
    case Readers.open(socket.assigns.session) do
      {:ok, reader} -> assign(socket, reader: reader, monitor: Process.monitor(reader))
      {:error, kind} -> assign(socket, state: {:error, kind})
    end
  end

  # The events

  @impl true
  # Each checkbox sends only its own change. The full form could be older than the last answer, and
  # a quick second click would then take back the first one.
  def handle_event("filter", %{"name" => name} = params, socket) do
    changed = if name == "tools", do: Filters.tools(), else: [name]
    names = socket.assigns.names
    # A browser sends the value of a checkbox only when it is on.
    names = if is_map_key(params, "value"), do: names ++ changed, else: names -- changed
    {:noreply, socket |> assign(names: Filters.known(names)) |> again()}
  end

  def handle_event("save", _params, socket) do
    Filters.save(socket.assigns.names)
    {:noreply, put_flash(socket, :info, "Saved as the default for all sessions")}
  end

  def handle_event("expand", _params, socket),
    do: {:noreply, socket |> assign(expand?: !socket.assigns.expand?) |> again()}

  def handle_event("jump", %{"n" => n}, socket) do
    names = Filters.known(["checkpoints" | socket.assigns.names])

    {:noreply,
     socket
     |> assign(names: names)
     |> fill({:from, String.to_integer(n)})
     |> push_event("focus-on", %{id: "entry-" <> n})}
  end

  def handle_event("earlier", _params, %{assigns: %{window: [first | _]}} = socket) do
    {:noreply,
     with_page(socket, {:before, first}, fn socket, page ->
       {window, gone} = Enum.split(Enum.map(page.items, & &1.n) ++ socket.assigns.window, @most)

       socket
       |> assign(window: window, earlier: page.earlier)
       |> assign(later: socket.assigns.later + length(gone))
       |> remove(gone)
       |> stream(:entries, Enum.reverse(page.items), at: 0)
       |> focus(List.last(page.items))
     end)}
  end

  def handle_event("later", _params, %{assigns: %{window: [_ | _] = window}} = socket) do
    {:noreply,
     with_page(socket, {:from, List.last(window) + 1}, fn socket, page ->
       {gone, window} = Enum.split(window ++ Enum.map(page.items, & &1.n), -@most)

       socket
       |> assign(window: window, later: page.later)
       |> assign(earlier: socket.assigns.earlier + length(gone))
       |> remove(gone)
       |> stream(:entries, page.items)
       |> focus(List.first(page.items))
     end)}
  end

  # A second click can come before the page has the first answer.
  def handle_event(side, _params, socket) when side in ["earlier", "later"],
    do: {:noreply, socket}

  # A call of a subagent
  def handle_event(event, %{"n" => n, "parent" => parent}, socket)
      when event in ["open", "close"] do
    {parent, n} = {String.to_integer(parent), String.to_integer(n)}

    {:noreply,
     inside(socket, parent, fn state ->
       open = List.delete(state.open, n)
       %{state | open: if(event == "open", do: [n | open], else: open)}
     end)}
  end

  def handle_event("open", %{"n" => n}, socket) do
    n = String.to_integer(n)

    case Reader.item(socket.assigns.reader, n, true) do
      {:ok, %{kind: :subagent}} ->
        {:noreply, inside(socket, n, fn _state -> %{place: {:from, 0}, open: []} end)}

      {:ok, item} ->
        {:noreply, put(socket, item)}

      {:error, kind} ->
        {:noreply, failed(socket, kind)}
    end
  end

  def handle_event("close", %{"n" => n}, socket) do
    n = String.to_integer(n)
    socket = assign(socket, subagents: Map.delete(socket.assigns.subagents, n))

    case Reader.item(socket.assigns.reader, n, false) do
      {:ok, item} -> {:noreply, put(socket, item)}
      {:error, kind} -> {:noreply, failed(socket, kind)}
    end
  end

  def handle_event("inside", %{"n" => n} = params, socket) do
    place =
      case params do
        %{"before" => before} -> {:before, String.to_integer(before)}
        %{"from" => from} -> {:from, String.to_integer(from)}
      end

    {:noreply, inside(socket, String.to_integer(n), &%{&1 | place: place})}
  end

  def handle_event("again", _params, socket) do
    if monitor = socket.assigns.monitor, do: Process.demonitor(monitor, [:flush])
    if reader = socket.assigns.reader, do: Reader.leave(reader)
    session = Sessions.get(socket.assigns.session.id) || socket.assigns.session

    {:noreply,
     socket
     |> stream(:entries, [], reset: true)
     |> assign(session: session, reader: nil, monitor: nil)
     |> clear(:loading)
     |> open()}
  end

  # The messages

  @impl true
  def handle_info({:reader, reader, result}, %{assigns: %{reader: reader}} = socket) do
    case result do
      {:ok, about} ->
        {:noreply,
         socket
         |> assign(state: :open, about: about, links: links(socket.assigns.session, about))
         |> fill({:from, 0})}

      {:error, kind} ->
        {:noreply, assign(socket, state: {:error, kind})}
    end
  end

  # An answer of the reader before "again"
  def handle_info({:reader, _reader, _result}, socket), do: {:noreply, socket}

  # After an error, the page already says why.
  def handle_info({:DOWN, monitor, :process, _, _}, %{assigns: %{monitor: monitor}} = socket) do
    if socket.assigns.state in [:loading, :open],
      do: {:noreply, failed(socket, :closed)},
      else: {:noreply, socket}
  end

  def handle_info({:DOWN, _monitor, :process, _, _}, socket), do: {:noreply, socket}

  def handle_info(:sessions_observed, socket), do: {:noreply, Refresh.soon(socket, &look/1)}
  def handle_info(:refresh, socket), do: {:noreply, Refresh.due(socket, &look/1)}

  # The page does not change below the reader. It only says that there is more.
  defp look(socket) do
    new = Sessions.get(socket.assigns.session.id)
    assign(socket, newer?: new != nil and new.sha != socket.assigns.session.sha)
  end

  @impl true
  def handle_async({:subagent, n}, result, socket) do
    result = with {:exit, _reason} <- result, do: {:ok, {:error, :failed}}
    {:ok, inside} = result

    # The entry can be closed, or not on the page, when the answer comes.
    with true <- is_map_key(socket.assigns.subagents, n) and n in socket.assigns.window,
         {:ok, item} <- Reader.item(socket.assigns.reader, n, true) do
      {:noreply, put(socket, Map.put(item, :inside, inside))}
    else
      _ -> {:noreply, socket}
    end
  end

  # The entries

  # After a change of the filters, the page stays at its first entry.
  defp again(%{assigns: %{state: :open}} = socket),
    do: fill(socket, {:from, List.first(socket.assigns.window, 0)})

  defp again(socket), do: socket

  defp fill(socket, place) do
    with_page(socket, place, fn socket, page ->
      # The rest of the session can have no entry of this selection.
      if page.items == [] and page.earlier > 0 do
        fill(socket, {:before, elem(place, 1)})
      else
        socket
        |> assign(window: Enum.map(page.items, & &1.n), subagents: %{})
        |> assign(earlier: page.earlier, later: page.later)
        |> stream(:entries, page.items, reset: true)
      end
    end)
  end

  defp with_page(socket, place, fun) do
    %{reader: reader, names: names, expand?: expand?} = socket.assigns

    case reader && Reader.page(reader, names, place, expand?) do
      {:ok, page} -> fun.(socket, page)
      {:error, kind} -> failed(socket, kind)
      nil -> socket
    end
  end

  defp put(socket, item) do
    if item.n in socket.assigns.window, do: stream_insert(socket, :entries, item), else: socket
  end

  # The place on the screen would jump, because entries come and go on the two sides.
  defp focus(socket, nil), do: socket
  defp focus(socket, item), do: push_event(socket, "focus-on", %{id: "entry-#{item.n}"})

  defp remove(socket, numbers),
    do: Enum.reduce(numbers, socket, &stream_delete_by_dom_id(&2, :entries, "entry-#{&1}"))

  defp failed(socket, kind) do
    socket |> stream(:entries, [], reset: true) |> clear({:error, kind})
  end

  # The read of a subagent looks in each checkpoint, so the page does not wait for it.
  defp inside(socket, n, change) do
    %{reader: reader, subagents: subagents} = socket.assigns
    state = change.(subagents[n] || %{place: {:from, 0}, open: []})

    socket =
      with false <- is_map_key(subagents, n),
           {:ok, item} <- Reader.item(reader, n, true),
           do: put(socket, Map.put(item, :inside, :loading)),
           else: (_ -> socket)

    socket
    |> assign(subagents: Map.put(subagents, n, state))
    |> start_async({:subagent, n}, fn -> Reader.subagent(reader, n, state.place, state.open) end)
  end

  # The page of Koba when it has the ticket, or the issue on GitHub.
  defp links(session, about) do
    tickets = for mark <- about.checkpoints, commit <- mark.commits, t <- commit.tickets, do: t
    github? = Workspace.clone(session.repository) != nil

    for ticket <- Enum.uniq(tickets), into: %{} do
      number = if ticket =~ ~r/\A\d+\z/, do: String.to_integer(ticket), else: ticket

      link =
        case Store.fetch(session.repository, number) do
          {:ok, _} -> ticket_path(%{repository: session.repository, number: number})
          _ when github? and is_integer(number) -> issue(session.repository, number)
          _ -> nil
        end

      {ticket, link}
    end
  end

  defp issue(repository, number), do: "https://github.com/#{repository}/issues/#{number}"

  # The page

  defp error(:busy),
    do: "#{Readers.limit()} other sessions are open. Close one of their pages, and try again."

  defp error(:closed), do: "Koba closed this session."
  defp error(:missing), do: "The transcript is not on this computer. Koba fetches nothing."
  defp error(:absent), do: "The newest checkpoint of this session has no transcript."
  defp error(:broken), do: "The transcript in the checkpoint is not complete."
  defp error(:timeout), do: "Git did not answer in time."
  defp error(_kind), do: "Koba cannot read the transcript."

  defp left_out(left_out) do
    [
      {left_out.broken, "not readable"},
      {left_out.unknown, "of an unknown type"},
      {left_out.sidechain, "of a subagent in an old format"}
    ]
    |> Enum.reject(&(elem(&1, 0) == 0))
    |> Enum.map_join(", ", fn {count, text} -> "#{count} #{text}" end)
  end

  defp tickets(links),
    do: Enum.sort_by(Map.keys(links), &{String.length(&1), &1})

  @impl true
  def render(assigns) do
    assigns = assign(assigns, shown: assigns.earlier + length(assigns.window) + assigns.later)

    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <.breadcrumb>
        <.breadcrumb_list>
          <.breadcrumb_item>
            <.link navigate={~p"/sessions"} class="transition-colors hover:text-foreground">
              Sessions
            </.link>
          </.breadcrumb_item>
          <.breadcrumb_separator />
          <.breadcrumb_item>
            <.link
              navigate={~p"/sessions?#{[repository: @session.repository]}"}
              class="break-all transition-colors hover:text-foreground"
            >
              {@session.repository}
            </.link>
          </.breadcrumb_item>
        </.breadcrumb_list>
      </.breadcrumb>

      <div class="space-y-2">
        <h1 id="title" class="text-2xl font-semibold tracking-tight break-words">
          {@session.title || "Session without a title"}
        </h1>
        <div
          id="about"
          class="flex flex-wrap items-center gap-x-4 gap-y-1.5 text-xs text-muted-foreground"
        >
          <span class="tabular-nums">
            {clock(@session.started_at, "%Y-%m-%d %H:%M")} to {clock(
              @session.last_at,
              "%Y-%m-%d %H:%M"
            )}
          </span>
          <span :if={@session.branch} class="inline-flex min-w-0 items-center gap-1 break-all">
            <.lucide name="lucide-git-branch" class="size-3 shrink-0" /> {@session.branch}
          </span>
          <.badge :if={@session.agent} variant="secondary">{@session.agent}</.badge>
          <span :if={@session.model} class="break-all">{@session.model}</span>
          <span :if={@session.tokens} title="Entire counted them, with the cache">
            {token_count(@session.tokens)}
          </span>
          <span :if={@links != %{}} id="tickets" class="inline-flex flex-wrap gap-x-2">
            <.ticket_links tickets={tickets(@links)} links={@links} />
          </span>
        </div>
      </div>

      <div
        id="redaction"
        class="flex flex-wrap items-center justify-between gap-3 rounded-lg border p-4 text-sm"
      >
        <p class="max-w-prose">
          Redaction can miss secrets, and it does not cover images. Read the file before you share it.
        </p>
        <a
          href={~p"/sessions/#{@session.id}/transcript"}
          download
          id="download"
          class={[button_variant(%{variant: "outline", size: "sm"}), "gap-2"]}
        >
          <.lucide name="lucide-download" class="size-4" /> Download the transcript
        </a>
      </div>

      <.alert :if={@newer?} id="newer">
        <.lucide name="lucide-info" />
        <.alert_title>This session has a newer checkpoint</.alert_title>
        <.alert_description>
          <.button type="button" size="sm" variant="outline" phx-click="again" class="mt-2">
            Read it
          </.button>
        </.alert_description>
      </.alert>

      <p :if={@state == :loading} id="loading" role="status" class="flex items-center gap-2 text-sm">
        <.lucide name="lucide-loader-circle" class="size-4 motion-safe:animate-spin" />
        Koba reads the transcript.
      </p>

      <.alert :if={match?({:error, _}, @state)} id="session-error">
        <.lucide name="lucide-info" />
        <.alert_title>{error(elem(@state, 1))}</.alert_title>
        <.alert_description>
          <.button type="button" size="sm" variant="outline" phx-click="again" class="mt-2">
            Try again
          </.button>
        </.alert_description>
      </.alert>

      <div :if={@state == :open} class="grid gap-6 lg:grid-cols-[16rem_minmax(0,1fr)]">
        <div>
          <.button
            type="button"
            id="panel-button"
            variant="outline"
            class="w-full lg:hidden"
            aria-expanded="false"
            aria-controls="panel"
            phx-click={
              JS.toggle_class("hidden", to: "#panel")
              |> JS.toggle_attribute({"aria-expanded", "true", "false"})
            }
          >
            Filters and checkpoints
          </.button>
          <aside
            id="panel"
            aria-label="Filters and checkpoints"
            class="mt-3 hidden space-y-6 text-sm lg:sticky lg:top-4 lg:mt-0 lg:block lg:max-h-[calc(100vh-2rem)] lg:overflow-y-auto"
          >
            <div id="filters" class="space-y-3">
              <fieldset>
                <legend class="pb-1 font-medium">Show</legend>
                <.filter
                  :for={{name, label} <- @labels}
                  name={name}
                  label={label}
                  count={@about.counts[name]}
                  on={name in @names}
                />
              </fieldset>
              <fieldset class="border-t pt-3">
                <legend class="sr-only">Tool calls</legend>
                <label class="flex cursor-pointer items-center gap-2 py-1 font-medium">
                  <input
                    type="checkbox"
                    id="filter-tools"
                    value="on"
                    phx-click="filter"
                    phx-value-name="tools"
                    checked={Enum.all?(@tools, &(elem(&1, 0) in @names))}
                  />
                  <span class="grow">Tool calls</span>
                  <span class="tabular-nums" data-count="tools">{@about.tools}</span>
                </label>
                <div class="pl-5">
                  <.filter
                    :for={{name, label} <- @tools}
                    name={name}
                    label={label}
                    count={@about.counts[name]}
                    on={name in @names}
                  />
                </div>
                <.filter
                  name="entire"
                  label="Calls that use Entire"
                  count={@about.counts["entire"]}
                  on={"entire" in @names}
                />
              </fieldset>
            </div>
            <div class="flex flex-col gap-2">
              <.button type="button" id="expand" size="sm" variant="outline" phx-click="expand">
                {if @expand?, do: "Close all tool calls", else: "Expand all tool calls"}
              </.button>
              <.button type="button" id="save" size="sm" variant="outline" phx-click="save">
                Save as default
              </.button>
            </div>
            <nav :if={@about.checkpoints != []} aria-label="Jump to" class="space-y-1">
              <h2 class="font-medium">Jump to</h2>
              <ul id="jump" class="max-h-72 overflow-y-auto">
                <li :for={mark <- @about.checkpoints}>
                  <button
                    type="button"
                    phx-click="jump"
                    phx-value-n={mark.n}
                    class="flex w-full items-center gap-2 rounded-md px-2 py-1 text-left text-xs hover:bg-muted"
                  >
                    <span class="grow">Checkpoint {mark.order}</span>
                    <code :if={mark.commits != []}>{String.slice(hd(mark.commits).sha, 0, 7)}</code>
                    <span class="tabular-nums text-muted-foreground">
                      {clock(mark.time, "%m-%d %H:%M")}
                    </span>
                  </button>
                </li>
              </ul>
            </nav>
          </aside>
        </div>

        <div class="min-w-0 space-y-4">
          <div class="space-y-1 text-xs text-muted-foreground">
            <p id="shown" role="status">
              {plural(@shown, "entry", "entries")} in this selection. The filters hide {@about.total -
                @shown}.
            </p>
            <p :if={@about.format == :compact} id="compact">
              Koba shows the compact transcript, which has no thinking.
            </p>
            <p :if={left_out(@about.left_out) != ""} id="left-out">
              Lines left out: {left_out(@about.left_out)}.
            </p>
          </div>
          <.button
            :if={@earlier > 0}
            id="earlier"
            type="button"
            variant="outline"
            class="w-full"
            phx-click="earlier"
          >
            Show earlier entries ({@earlier})
          </.button>
          <div id="entries" phx-update="stream" class="space-y-3">
            <.entry :for={{id, item} <- @streams.entries} id={id} item={item} links={@links} />
          </div>
          <.button
            :if={@later > 0}
            id="later"
            type="button"
            variant="outline"
            class="w-full"
            phx-click="later"
          >
            Show later entries ({@later})
          </.button>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
