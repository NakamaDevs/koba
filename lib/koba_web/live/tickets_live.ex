defmodule KobaWeb.TicketsLive do
  use KobaWeb, :live_view

  alias Koba.{Cleanup, Observer, Workspace}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Observer.subscribe()
      Workspace.subscribe()
      Cleanup.subscribe()
    end

    {:ok, load(socket)}
  end

  @impl true
  def handle_info(event, socket)
      when event in [:observed, :workspace_observed, :cleanup_observed],
      do: {:noreply, load(socket)}

  defp load(socket) do
    repository = Application.fetch_env!(:koba, :repository)
    %{tickets: tickets, last_good_read: read_at} = Observer.report(repository)
    tickets = Workspace.with_progress(tickets)
    waiting = Enum.filter(tickets, &(&1.finding.waiting_for == :person))

    assign(socket,
      page_title: "Tickets",
      repository: repository,
      read_at: read_at,
      done: Cleanup.report(),
      waiting: Enum.sort_by(waiting, & &1.finding.since, DateTime),
      tickets: Enum.sort_by(tickets, &{&1.finding.state, &1.number})
    )
  end

  defp missing(%{missing_releases: []}), do: nil
  defp missing(%{missing_releases: missing}), do: Enum.join(missing, ", ")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">{@repository}</h1>
        <p id="last-good-read" class="text-sm text-muted-foreground">
          Last good read: {read_time(@read_at)}
        </p>
      </div>

      <.card id="waiting-for-you">
        <.card_header>
          <.card_title class="text-lg">Waiting for you ({length(@waiting)})</.card_title>
          <.card_description :if={@waiting == []}>No ticket waits for you.</.card_description>
        </.card_header>
        <.card_content :if={@waiting != []}>
          <ul class="divide-y">
            <li :for={ticket <- @waiting} class="space-y-1 py-4 first:pt-0 last:pb-0">
              <div class="flex items-start justify-between gap-4">
                <.link
                  navigate={~p"/tickets/#{ticket.number}"}
                  class="font-medium underline-offset-4 hover:underline"
                >
                  #{ticket.number} {ticket.title}
                </.link>
                <.state_badge finding={ticket.finding} />
              </div>
              <p class="text-sm">{ticket.finding.quote}</p>
              <p class="text-sm text-muted-foreground">
                Since {Calendar.strftime(ticket.finding.since, "%Y-%m-%d")}
              </p>
            </li>
          </ul>
        </.card_content>
      </.card>

      <.card>
        <.card_header>
          <.card_title class="text-lg">All open tickets ({length(@tickets)})</.card_title>
        </.card_header>
        <.card_content class="overflow-x-auto">
          <.table class="[&_th]:px-3 [&_td]:px-3">
            <.table_header>
              <.table_row>
                <.table_head>Ticket</.table_head>
                <.table_head>State</.table_head>
                <.table_head>Step</.table_head>
                <.table_head class="text-center whitespace-nowrap">Waits for</.table_head>
                <.table_head class="whitespace-nowrap">Not in main</.table_head>
              </.table_row>
            </.table_header>
            <.table_body>
              <.table_row :for={ticket <- @tickets} id={"ticket-#{ticket.number}"}>
                <.table_cell>
                  <.link
                    navigate={~p"/tickets/#{ticket.number}"}
                    class="font-medium underline-offset-4 hover:underline"
                  >
                    #{ticket.number} {ticket.title}
                  </.link>
                </.table_cell>
                <.table_cell><.state_badge finding={ticket.finding} /></.table_cell>
                <.table_cell><.step step={ticket.step} /></.table_cell>
                <.table_cell>
                  <.wait_label wait={ticket.finding.waiting_for} detail={missing(ticket.finding)} />
                </.table_cell>
                <.table_cell data-column="local">
                  <.local_work work={ticket.work} />
                </.table_cell>
              </.table_row>
            </.table_body>
          </.table>
        </.card_content>
      </.card>

      <.card id="done">
        <.card_header>
          <.card_title class="text-lg">
            Done, still on this computer ({length(@done.tickets)})
          </.card_title>
          <.card_description>
            {length(@done.tickets)} of {@done.closed} closed tickets left worktrees or branches here: {size(
              @done.kb
            )}, of which {size(@done.safe_kb)} is safe to clean. Koba removes nothing. Last read: {read_time(
              @done.read_at
            )}
          </.card_description>
        </.card_header>
        <.card_content class="overflow-x-auto">
          <.table class="[&_th]:px-3 [&_td]:px-3">
            <.table_header>
              <.table_row>
                <.table_head>Ticket</.table_head>
                <.table_head>On this computer</.table_head>
                <.table_head class="text-right">Size</.table_head>
                <.table_head>Clean up</.table_head>
              </.table_row>
            </.table_header>
            <.table_body>
              <.table_row :for={ticket <- @done.tickets} id={"done-#{ticket.number}"}>
                <.table_cell>
                  <a href={ticket.url} class="font-medium underline-offset-4 hover:underline">
                    #{ticket.number} {ticket.title}
                  </a>
                  <p class="text-xs text-muted-foreground">Closed {ticket.closed_on}</p>
                </.table_cell>
                <.leftovers group={ticket} />
              </.table_row>
              <.table_row :if={@done.other.items != []} id="done-other">
                <.table_cell>
                  <p class="font-medium">No ticket number in the name</p>
                </.table_cell>
                <.leftovers group={@done.other} />
              </.table_row>
            </.table_body>
          </.table>
        </.card_content>
      </.card>

      <.card :if={@done.shared != []} id="shared">
        <.card_header>
          <.card_title class="text-lg">Shared by all worktrees</.card_title>
          <.card_description>
            More than one worktree or project can use these, so they do not go with a ticket.
            A Docker volume with a ticket number belongs to that ticket.
          </.card_description>
        </.card_header>
        <.card_content>
          <ul class="divide-y text-sm">
            <li :for={item <- @done.shared} class="flex items-center gap-3 py-2">
              <.lucide name="lucide-database" />
              <span class="font-medium">{item["name"]}</span>
              <span class="min-w-0 flex-1 truncate font-mono text-xs text-muted-foreground">
                {item["path"]}
              </span>
              <span class="tabular-nums">{size(item["kb"])}</span>
            </li>
          </ul>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end

  attr :group, :map, required: true

  defp leftovers(assigns) do
    {verdict, reasons} = assigns.group.verdict
    folders = Enum.count(assigns.group.items, & &1["folder"])

    assigns =
      assign(assigns,
        verdict: verdict,
        reasons: reasons,
        folders: folders,
        branches: length(assigns.group.items) - folders
      )

    ~H"""
    <.table_cell class="text-xs">
      <details>
        <summary class="cursor-pointer whitespace-nowrap">
          {[
            @folders > 0 && plural(@folders, "worktree"),
            @branches > 0 && plural(@branches, "branch", "branches")
          ]
          |> Enum.filter(& &1)
          |> Enum.join(", ")}
        </summary>
        <ul class="mt-2 space-y-2">
          <li :for={item <- @group.items}>
            <p class="font-mono break-all">{item["folder"] || item["branch"]}</p>
            <p class="text-muted-foreground">
              {[size(item["kb"]) | item_text(item)] |> Enum.join(", ")}
            </p>
          </li>
        </ul>
      </details>
    </.table_cell>
    <.table_cell class="text-right text-xs whitespace-nowrap tabular-nums">
      <p class="text-sm">{size(@group.kb)}</p>
      <p class="text-muted-foreground">{size(@group.build_kb)} build</p>
    </.table_cell>
    <.table_cell class="space-y-1 text-xs">
      <.badge
        variant="outline"
        data-verdict={@verdict}
        class={"gap-1 whitespace-nowrap " <> verdict_color(@verdict)}
      >
        <.lucide name={verdict_icon(@verdict)} /> {verdict_text(@verdict)}
      </.badge>
      <p :for={reason <- @reasons} class="text-muted-foreground">{reason}</p>
    </.table_cell>
    """
  end

  defp item_text(item) do
    case Cleanup.verdict([item]) do
      {:safe, []} -> ["safe to clean"]
      {_, reasons} -> reasons
    end
  end

  defp verdict_text(:safe), do: "safe to clean"
  defp verdict_text(:check), do: "check first"
  defp verdict_text(:in_use), do: "in use"

  defp verdict_icon(:safe), do: "lucide-check"
  defp verdict_icon(:check), do: "lucide-triangle-alert"
  defp verdict_icon(:in_use), do: "lucide-play"

  defp verdict_color(:safe),
    do:
      "border-transparent bg-emerald-100 text-emerald-800 dark:bg-emerald-950 dark:text-emerald-300"

  defp verdict_color(:check),
    do: "border-transparent bg-amber-100 text-amber-900 dark:bg-amber-950 dark:text-amber-300"

  defp verdict_color(:in_use),
    do: "border-transparent bg-sky-100 text-sky-900 dark:bg-sky-950 dark:text-sky-300"

  defp size(nil), do: "size not known"
  defp size(kb) when kb >= 1_048_576, do: "#{Float.round(kb / 1_048_576, 1)} GB"
  defp size(kb), do: "#{round(kb / 1024)} MB"
end
