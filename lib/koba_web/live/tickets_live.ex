defmodule KobaWeb.TicketsLive do
  use KobaWeb, :live_view

  alias Koba.{Observer, Workspace}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Observer.subscribe()
      Workspace.subscribe()
    end

    {:ok, load(socket)}
  end

  @impl true
  def handle_info(event, socket) when event in [:observed, :workspace_observed],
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
    </Layouts.app>
    """
  end
end
