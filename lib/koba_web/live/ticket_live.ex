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
      <.breadcrumb>
        <.breadcrumb_list>
          <.breadcrumb_item>
            <.link navigate={~p"/"} class="transition-colors hover:text-foreground">Tickets</.link>
          </.breadcrumb_item>
          <.breadcrumb_separator />
          <.breadcrumb_item>
            <.breadcrumb_page>#{@ticket.number}</.breadcrumb_page>
          </.breadcrumb_item>
        </.breadcrumb_list>
      </.breadcrumb>

      <div class="flex flex-wrap items-start justify-between gap-4">
        <div class="space-y-2">
          <h1 class="text-2xl font-semibold tracking-tight">#{@ticket.number} {@ticket.title}</h1>
          <.state_badge finding={@ticket.finding} />
        </div>
        <a href={@ticket.url} class={button_variant(%{variant: "outline", size: "sm"})}>
          Open the issue <.icon name="hero-arrow-top-right-on-square" class="ml-2 size-4" />
        </a>
      </div>

      <.card>
        <.card_header>
          <.card_title class="text-lg">Evidence</.card_title>
          <.card_description>
            Rule: <code>{@ticket.finding.rule}</code>
            <span :if={@ticket.finding.since}>
              · Since {Calendar.strftime(@ticket.finding.since, "%Y-%m-%d")}
            </span>
          </.card_description>
        </.card_header>
        <.card_content class="space-y-4">
          <p :if={@ticket.finding.missing_releases != []}>
            Missing releases: {Enum.join(@ticket.finding.missing_releases, ", ")}
          </p>
          <blockquote :if={@ticket.finding.quote} class="border-l-2 pl-4 italic">
            {@ticket.finding.quote}
          </blockquote>
          <p :if={!@ticket.finding.quote} class="text-sm text-muted-foreground">
            No text supports a state for this ticket.
          </p>
          <a
            :if={@ticket.finding.source_url}
            href={@ticket.finding.source_url}
            class={button_variant(%{variant: "link", size: "sm"}) <> " px-0!"}
          >
            Source
          </a>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
