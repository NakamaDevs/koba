defmodule KobaWeb.SessionsLive do
  @moduledoc "The agent sessions of all repositories, by day. See `docs/specs/k26-sessions.md`."
  use KobaWeb, :live_view

  alias Koba.{Sessions, Tasks}
  alias KobaWeb.Refresh

  @page 50
  # The page names at most this many absent checkpoints of a repository.
  @absent 20

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Sessions.subscribe()
    {:ok, assign(socket, page_title: "Sessions", absent_limit: @absent)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    only = if params["repository"] not in [nil, ""], do: to_string(params["repository"])
    {:noreply, socket |> assign(only: only, count: @page) |> load()}
  end

  @impl true
  def handle_event("select", %{"repository" => name}, socket) do
    path = if name == "", do: ~p"/sessions", else: ~p"/sessions?#{[repository: name]}"
    {:noreply, push_patch(socket, to: path)}
  end

  def handle_event("more", _params, socket) do
    %{only: only, last: last, count: count} = socket.assigns

    {:noreply,
     socket |> assign(count: count + @page) |> add(Sessions.list(only, @page + 1, last))}
  end

  @impl true
  def handle_info(:sessions_observed, socket), do: {:noreply, Refresh.soon(socket, &load/1)}
  def handle_info(:refresh, socket), do: {:noreply, Refresh.due(socket, &load/1)}

  defp load(socket) do
    %{only: only, count: count} = socket.assigns
    all = Sessions.repositories()
    shown = Enum.filter(all, &(only in [nil, &1.repository]))

    socket
    |> assign(
      repositories: all,
      read_at: Sessions.read_at(),
      total: shown |> Enum.map(& &1.sessions) |> Enum.sum(),
      unread: shown |> Enum.map(& &1.unread) |> Enum.sum(),
      notices: Enum.filter(shown, &notice?/1),
      last: nil
    )
    |> stream(:rows, [], reset: true)
    |> add(Sessions.list(only, count + 1), count)
  end

  # The list has one row more than the page needs, to know if there are more.
  defp add(socket, sessions, count \\ @page) do
    {rows, last} =
      sessions
      |> Enum.take(count)
      |> Enum.map_reduce(socket.assigns.last, fn session, last ->
        day = day(session)

        {%{id: session.id, day: if(last == nil or day(last) != day, do: day), session: session},
         session}
      end)

    socket
    |> assign(last: last, more?: length(sessions) > count)
    |> stream(:rows, rows)
  end

  defp day(session),
    do: session.last_at |> Tasks.Schedule.to_local() |> Calendar.strftime("%A, %Y-%m-%d")

  defp hour(session),
    do: session.last_at |> Tasks.Schedule.to_local() |> Calendar.strftime("%H:%M")

  defp notice?(row),
    do: row.error || row.legacy || row.absent != [] || row.problems != %{} || empty?(row)

  # There is a sign of Entire, but no checkpoint.
  defp empty?(row), do: row.sessions == 0 and row.problems == %{} and row.error == nil

  defp problem("missing"), do: "not on this computer"
  defp problem("broken"), do: "with data that Koba cannot read"
  defp problem("path"), do: "with a path that Koba refuses"
  defp problem("large"), do: "with a metadata file that is too large"

  defp no_title(%{read_sha: nil}), do: "Title not read yet"
  defp no_title(%{problem: nil}), do: "No title"
  defp no_title(%{problem: "missing"}), do: "No title: the transcript is not on this computer"
  defp no_title(%{problem: "absent"}), do: "No title: the checkpoint has no transcript"
  defp no_title(_session), do: "No title: Koba cannot read the transcript"

  defp tokens(tokens) do
    case tokens |> Map.values() |> Enum.sum() do
      sum when sum >= 999_950 -> "#{Float.round(sum / 1_000_000, 1)}M tokens"
      sum when sum >= 1000 -> "#{Float.round(sum / 1000, 1)}k tokens"
      sum -> plural(sum, "token")
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div class="space-y-1">
        <h1 class="text-2xl font-semibold tracking-tight">Sessions</h1>
        <p class="max-w-2xl text-sm text-muted-foreground">
          The agent sessions in the Entire checkpoints on this computer. Koba reads them without the
          network. Entire counted the tokens, and the number includes the cache.
        </p>
        <p id="sessions-read" class="text-sm text-muted-foreground">
          Last good read: {read_time(@read_at)}<span :if={@unread > 0} id="unread">. Koba still
          reads {plural(@unread, "title")}</span>
        </p>
      </div>

      <form :if={@repositories != []} id="repository" phx-change="select">
        <select
          name="repository"
          aria-label="Repository"
          class="h-9 max-w-full rounded-md border border-input bg-background px-3 text-sm"
        >
          <option value="">All repositories</option>
          <option
            :for={row <- @repositories}
            value={row.repository}
            selected={row.repository == @only}
          >
            {row.repository} ({row.sessions})
          </option>
        </select>
      </form>

      <.card :if={@notices != []} id="notices">
        <%!-- The ID has the repository, so that another selection opens or closes it again. --%>
        <details
          id={"notices-of-" <> slug(@only || "all")}
          open={@total == 0}
          phx-mounted={JS.ignore_attributes("open")}
        >
          <summary class="cursor-pointer p-4 text-sm font-medium">
            Not everything is here: {plural(length(@notices), "repository", "repositories")}
          </summary>
          <div class="divide-y border-t">
            <.notice :for={row <- @notices} row={row} limit={@absent_limit} />
          </div>
        </details>
      </.card>

      <.alert :if={@total == 0} id="no-sessions">
        <.lucide name="lucide-info" />
        <.alert_title>
          {if @read_at, do: "No session", else: "Koba did not read the checkpoints yet"}
        </.alert_title>
        <.alert_description>
          {if @read_at,
            do: "Koba shows a session when a local clone has a checkpoint of Entire for it.",
            else: "The list comes after the first read of the workspace."}
        </.alert_description>
      </.alert>

      <div id="sessions" phx-update="stream" class="space-y-3">
        <div :for={{id, row} <- @streams.rows} id={id} class="group/row">
          <h2 :if={row.day} class="pt-4 pb-3 text-sm font-medium group-first/row:pt-0">{row.day}</h2>
          <article class="space-y-2 rounded-lg border bg-card p-4 text-sm">
            <h3
              data-column="title"
              class={["font-medium break-words", !row.session.title && "text-muted-foreground"]}
            >
              {row.session.title || no_title(row.session)}
            </h3>
            <div class="flex flex-wrap items-center gap-x-4 gap-y-1.5 text-xs text-muted-foreground">
              <span data-column="time" class="tabular-nums">{hour(row.session)}</span>
              <span data-column="repository" class="inline-flex min-w-0 items-center gap-1 break-all">
                <.lucide name="lucide-folder-git-2" class="size-3 shrink-0" />
                {row.session.repository}
              </span>
              <span
                :if={row.session.branch}
                data-column="branch"
                class="inline-flex min-w-0 items-center gap-1 break-all"
              >
                <.lucide name="lucide-git-branch" class="size-3 shrink-0" />
                {row.session.branch}
              </span>
              <.badge :if={row.session.agent} variant="secondary" data-column="agent">
                {row.session.agent}
              </.badge>
              <span :if={row.session.model} data-column="model" class="break-all">
                {row.session.model}
              </span>
              <span data-column="checkpoints">{plural(row.session.checkpoints, "checkpoint")}</span>
              <span :if={row.session.tokens} data-column="tokens">{tokens(row.session.tokens)}</span>
            </div>
          </article>
        </div>
      </div>

      <.button :if={@more?} id="more" type="button" variant="outline" phx-click="more">
        Show more sessions
      </.button>
    </Layouts.app>
    """
  end

  attr :row, :map, required: true
  attr :limit, :integer, required: true

  defp notice(assigns) do
    ~H"""
    <section id={"notice-" <> slug(@row.repository)} class="space-y-2 p-4 text-sm">
      <h2 class="font-medium break-all">{@row.repository}</h2>
      <p :if={@row.error} data-notice="error">
        The last read failed ({@row.error}). The last good read was: {read_time(@row.read_at)}.
      </p>
      <p :if={@row.legacy} data-notice="legacy">
        This clone has checkpoints in the old format of Entire, the branch <code>entire/checkpoints/v1</code>. Koba does not support this format.
      </p>
      <div :if={@row.fetch} data-notice="fetch" class="space-y-2">
        <p>
          No checkpoint in the current format is on this computer. Koba does not use the network, so it does not know if the
          server has them. To get them, run this command in the clone:
        </p>
        <pre class="overflow-x-auto rounded-lg border p-3 text-xs select-all" phx-no-format>{@row.fetch}</pre>
      </div>
      <p :if={empty?(@row) && !@row.fetch && !@row.legacy} data-notice="no-command">
        No checkpoint is on this computer, and Koba found no valid address to get them from.
      </p>
      <p :for={{kind, count} <- @row.problems} data-notice={kind}>
        {plural(count, "checkpoint")} {problem(kind)}
      </p>
      <details :if={@row.absent != []} data-notice="absent">
        <summary class="cursor-pointer">
          {plural(length(@row.absent), "checkpoint")} that a commit names: not on this computer
        </summary>
        <ul class="mt-2 space-y-1 font-mono text-xs break-all text-muted-foreground">
          <li :for={id <- Enum.take(@row.absent, @limit)}>{id}</li>
          <li :if={length(@row.absent) > @limit}>and {length(@row.absent) - @limit} more</li>
        </ul>
      </details>
    </section>
    """
  end
end
