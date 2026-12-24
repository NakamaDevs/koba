defmodule KobaWeb.TicketLive do
  use KobaWeb, :live_view

  alias Koba.Tickets.Store

  @impl true
  def mount(%{"number" => number}, _session, socket) do
    with {number, ""} <- Integer.parse(number),
         {:ok, ticket} <- Store.fetch(Application.fetch_env!(:koba, :repository), number) do
      {:ok, assign(socket, ticket: ticket, page_title: "##{number}")}
    else
      _ -> {:ok, socket |> put_flash(:error, "Ticket not found") |> push_navigate(to: ~p"/")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <h1 class="text-2xl font-semibold">#{@ticket.number} {@ticket.title}</h1>
      <p><a href={@ticket.url} class="underline">Open the issue</a></p>
      <dl class="mt-6 space-y-3">
        <div>
          <dt class="text-sm opacity-70">State</dt>
          <dd>{@ticket.finding.state}</dd>
        </div>
        <div>
          <dt class="text-sm opacity-70">Rule</dt>
          <dd>{@ticket.finding.rule}</dd>
        </div>
        <div :if={@ticket.finding.missing_releases != []}>
          <dt class="text-sm opacity-70">Missing releases</dt>
          <dd>{Enum.join(@ticket.finding.missing_releases, ", ")}</dd>
        </div>
        <div :if={@ticket.finding.quote}>
          <dt class="text-sm opacity-70">
            Evidence, {Calendar.strftime(@ticket.finding.since, "%Y-%m-%d")}
          </dt>
          <dd>
            <blockquote class="border-l-2 border-base-300 pl-3">{@ticket.finding.quote}</blockquote>
            <a href={@ticket.finding.source_url} class="underline">Source</a>
          </dd>
        </div>
      </dl>
    </Layouts.app>
    """
  end
end
