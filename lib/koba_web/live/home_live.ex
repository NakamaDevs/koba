defmodule KobaWeb.HomeLive do
  @moduledoc "What is pressing in all repositories."
  use KobaWeb, :live_view

  alias Koba.{Board, Observer, Workspace}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Observer.subscribe()
      Workspace.subscribe()
    end

    {:ok, socket |> assign(page_title: "Home") |> load()}
  end

  @impl true
  def handle_info(event, socket) when event in [:observed, :workspace_observed],
    do: {:noreply, load(socket)}

  defp load(socket),
    do: assign(socket, report: Board.report(), config_error: Workspace.report().config_error)

  @impl true
  def render(assigns) do
    # Not with the name of the saved value: LiveView would compare it with that one, and not with the
    # last one on the page.
    board = Board.with_agents(assigns.report, assigns.work)

    in_work =
      board.tickets
      |> Enum.filter(&(Board.in_work?(&1) and &1.finding.waiting_for != :person))
      |> Enum.sort_by(
        &{-((&1.step && &1.step.number) || 0), &1.repository, Board.order(&1.number)}
      )

    {busy, quiet} = Enum.split_with(board.repositories, &(&1.active > 0 or &1.in_work > 0))

    assigns =
      assign(assigns,
        board: board,
        in_work: in_work,
        busy: Enum.sort_by(busy, &{-&1.waiting, -&1.in_work, -&1.active, -&1.open}),
        quiet: Enum.filter(quiet, &(&1.open > 0))
      )

    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">Home</h1>
        <p id="last-good-read" class="text-sm text-muted-foreground">
          All repositories. Last good read: {read_time(@board.read_at)}
        </p>
      </div>

      <.config_notice error={@config_error} />

      <.card
        :if={@work.asking != %{}}
        id="agent-questions"
        class="border-2 border-amber-500 dark:border-amber-500/70"
      >
        <.card_header>
          <.card_title class="text-lg">
            Questions of the agents ({map_size(@work.asking)})
          </.card_title>
          <.card_description>
            These agents stopped, and each one waits for your decision.
          </.card_description>
        </.card_header>
        <.card_content>
          <ul class="divide-y">
            <li
              :for={asking <- Enum.sort_by(Map.values(@work.asking), & &1.run.changed_at, DateTime)}
              data-question-of={asking.run.number}
              class="space-y-1 py-3 first:pt-0 last:pb-0"
            >
              <.repository_name repository={asking.run.repository} />
              <p class="text-sm">
                {if asking.run.number =~ "-", do: asking.run.number, else: "#" <> asking.run.number} {asking.run.title}
              </p>
              <.question_line asking={asking} />
            </li>
          </ul>
        </.card_content>
      </.card>

      <div class="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        <.link
          :for={repository <- @busy}
          id={"home-" <> slug(repository.name)}
          navigate={tickets_path([repository.name])}
          class="rounded-xl"
        >
          <.card class="h-full transition-colors hover:bg-accent">
            <.card_content class="space-y-1 p-4">
              <p class="flex items-center gap-2 font-medium">
                <.lucide name="lucide-folder-git-2" class="text-muted-foreground" />
                <span class="truncate">{repository.name}</span>
              </p>
              <p class="text-sm text-muted-foreground">{plural(repository.open, "open ticket")}</p>
              <p class="flex flex-wrap gap-x-3 text-sm">
                <span :if={repository.active > 0}>{repository.active} started</span>
                <span :if={repository.waiting > 0}>{repository.waiting} for you</span>
                <span :if={repository.in_work > 0}>{repository.in_work} in work here</span>
              </p>
            </.card_content>
          </.card>
        </.link>
      </div>

      <p :if={@quiet != []} id="quiet" class="text-sm text-muted-foreground">
        {plural(length(@quiet), "more repository has", "more repositories have")} tickets that nobody started.
        <.link navigate={~p"/repositories"} class="underline underline-offset-4">
          See all repositories
        </.link>
      </p>

      <.waiting_card tickets={@board.waiting} work={@work} />

      <.card :if={@in_work != []} id="in-work">
        <.card_header>
          <.card_title class="text-lg">In work on this computer ({length(@in_work)})</.card_title>
          <.card_description>
            These tickets have commits or changes that are not merged.
          </.card_description>
        </.card_header>
        <.card_content>
          <ul class="divide-y">
            <li
              :for={ticket <- @in_work}
              class="flex flex-wrap items-start justify-between gap-4 py-4 first:pt-0 last:pb-0"
            >
              <div class="min-w-0 flex-1 basis-64 space-y-1">
                <.repository_name repository={ticket.repository} />
                <p>
                  <.link
                    navigate={ticket_path(ticket)}
                    class="font-medium underline-offset-4 hover:underline"
                  >
                    {number(ticket.number)} {ticket.title}
                  </.link>
                </p>
              </div>
              <.step step={Koba.Work.step(@work.active, ticket)} />
              <div class="w-40"><.local_work work={ticket.work} /></div>
              <.work_button ticket={ticket} work={@work} />
            </li>
          </ul>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
