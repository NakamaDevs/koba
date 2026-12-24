defmodule KobaWeb.TicketsLive do
  use KobaWeb, :live_view

  alias Koba.Observer

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Observer.subscribe()
    {:ok, load(socket)}
  end

  @impl true
  def handle_info(:observed, socket), do: {:noreply, load(socket)}

  defp load(socket) do
    repository = Application.fetch_env!(:koba, :repository)
    %{tickets: tickets, last_good_read: read_at} = Observer.report(repository)
    waiting = Enum.filter(tickets, &(&1.finding.waiting_for == :person))

    assign(socket,
      page_title: "Tickets",
      repository: repository,
      read_at: read_at,
      waiting: Enum.sort_by(waiting, & &1.finding.since, DateTime),
      tickets: Enum.sort_by(tickets, &{&1.finding.state, &1.number})
    )
  end

  defp waits_for(%{missing_releases: [], waiting_for: waiting_for}), do: waiting_for
  defp waits_for(%{missing_releases: missing}), do: Enum.join(missing, ", ")

  defp read_time(nil), do: "none"
  defp read_time(time), do: Calendar.strftime(time, "%Y-%m-%d %H:%M UTC")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <h1 class="text-2xl font-semibold">{@repository}</h1>
      <p id="last-good-read" class="text-sm opacity-70">Last good read: {read_time(@read_at)}</p>

      <section id="waiting-for-you" class="mt-6">
        <h2 class="text-xl font-semibold">Waiting for you ({length(@waiting)})</h2>
        <p :if={@waiting == []} class="mt-2">No ticket waits for you.</p>
        <ul class="mt-2 space-y-3">
          <li :for={ticket <- @waiting} class="rounded border border-base-300 p-3">
            <.link navigate={~p"/tickets/#{ticket.number}"} class="font-medium underline">
              #{ticket.number} {ticket.title}
            </.link>
            <p class="mt-1">{ticket.finding.quote}</p>
            <p class="text-sm opacity-70">
              Since {Calendar.strftime(ticket.finding.since, "%Y-%m-%d")}
            </p>
          </li>
        </ul>
      </section>

      <section class="mt-8">
        <h2 class="text-xl font-semibold">All open tickets ({length(@tickets)})</h2>
        <table class="mt-2 w-full text-left">
          <thead>
            <tr>
              <th class="py-1">Ticket</th>
              <th>State</th>
              <th>Waits for</th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={ticket <- @tickets}
              id={"ticket-#{ticket.number}"}
              class="border-t border-base-300"
            >
              <td class="py-1 pr-4">
                <.link navigate={~p"/tickets/#{ticket.number}"} class="underline">
                  #{ticket.number} {ticket.title}
                </.link>
              </td>
              <td class="pr-4">{ticket.finding.state}</td>
              <td>{waits_for(ticket.finding)}</td>
            </tr>
          </tbody>
        </table>
      </section>
    </Layouts.app>
    """
  end
end
