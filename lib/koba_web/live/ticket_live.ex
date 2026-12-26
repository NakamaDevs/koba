defmodule KobaWeb.TicketLive do
  use KobaWeb, :live_view

  alias Koba.{Flow, Work}

  @impl true
  def mount(%{"owner" => owner, "name" => name, "number" => number}, _session, socket) do
    # GitHub has 7, and Linear has APP-7.
    number = if number =~ ~r/\A\d+\z/, do: String.to_integer(number), else: number

    with {:ok, ticket} <- Koba.Board.ticket("#{owner}/#{name}", number) do
      {:ok,
       socket
       |> assign(ticket: ticket, page_title: "#{name} #{number(number)}")
       |> KobaWeb.WorkHook.load_runs(ticket)
       |> KobaWeb.WorkHook.show_question()}
    else
      _ ->
        {:ok, socket |> put_flash(:error, "Ticket not found") |> push_navigate(to: ~p"/tickets")}
    end
  end

  defp early([run | _], %{questions: [_ | _] = questions}),
    do: %{run: run, questions: questions, texts: Enum.map(questions, & &1.parts["question"])}

  defp early(_runs, _story), do: nil

  @impl true
  def render(assigns) do
    asking = Work.of(assigns.work.asking, assigns.ticket)
    active = Work.of(assigns.work.active, assigns.ticket)

    finding = Koba.Board.with_agent(assigns.ticket, assigns.work).finding

    assigns =
      assign(assigns,
        # Not a new `ticket`: LiveView would compare it with the saved one, and not with the last
        # one on the page.
        finding: finding,
        step: Work.step(assigns.work.active, assigns.ticket),
        asking: asking,
        # The page shows a question also when Koba still works on the steps before it.
        callout: asking || early(assigns.runs, assigns.story),
        # Then the steps are in the card of the agent. A closed ticket is at step 20, also when its
        # agent stopped before.
        steps?: assigns.story != nil and (active != nil or finding.state != :done),
        # The callout says it. Without an active agent, the button starts one, so it stays.
        decides?: asking != nil and active != nil
      )

    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <.breadcrumb>
        <.breadcrumb_list>
          <.breadcrumb_item>
            <.link navigate={~p"/tickets"} class="transition-colors hover:text-foreground">
              Tickets
            </.link>
          </.breadcrumb_item>
          <.breadcrumb_separator />
          <.breadcrumb_item>
            <.link
              navigate={tickets_path([@ticket.repository])}
              class="transition-colors hover:text-foreground"
            >
              {@ticket.repository}
            </.link>
          </.breadcrumb_item>
          <.breadcrumb_separator />
          <.breadcrumb_item>
            <.breadcrumb_page>{number(@ticket.number)}</.breadcrumb_page>
          </.breadcrumb_item>
        </.breadcrumb_list>
      </.breadcrumb>

      <div class="flex flex-wrap items-start justify-between gap-4">
        <div class="space-y-2">
          <h1 class="text-2xl font-semibold tracking-tight">
            {number(@ticket.number)} {@ticket.title}
          </h1>
          <.state_badge finding={@finding} />
        </div>
        <div class="flex items-center gap-2">
          <.work_button :if={!@decides?} ticket={@ticket} work={@work} />
          <a href={@ticket.url} class={button_variant(%{variant: "outline", size: "sm"})}>
            Open the issue <.lucide name="lucide-external-link" class="ml-2" />
          </a>
        </div>
      </div>

      <.decision :if={@callout} asking={@callout} work={@work} />

      <.card :if={@runs != []} id="agent">
        <.card_header>
          <.card_title class="text-lg">Agent</.card_title>
          <.card_description>
            <span :if={@story}>Koba does one step after the other, and decides by itself.</span>
            <span :if={!@story}>
              The agent says its own step. Below, Git, the pull requests, and the board also count.
            </span>
            <.link
              navigate={~p"/steps?#{[repo: @ticket.repository]}"}
              class="underline underline-offset-4"
            >
              Change the instructions
            </.link>
          </.card_description>
        </.card_header>
        <.card_content class="space-y-6">
          <.story_run :if={@story} run={hd(@runs)} story={@story} work={@work} asking={@asking} />
          <.work_run :if={!@story} run={hd(@runs)} work={@work} asking={@asking} />
          <details :if={tl(@runs) != []} id="earlier-agents">
            <summary class="cursor-pointer text-sm">Earlier agents ({length(@runs) - 1})</summary>
            <ul class="mt-2 divide-y text-sm">
              <li :for={run <- tl(@runs)} class="space-y-1 py-2">
                <p class="flex flex-wrap gap-3">
                  <.work_state run={run} />
                  <span class="text-muted-foreground">{local_time(run.started_at)}</span>
                </p>
                <p class="line-clamp-3">{KobaWeb.Markdown.plain(run.message)}</p>
              </li>
            </ul>
          </details>
        </.card_content>
      </.card>

      <.card :if={@step && !@steps?}>
        <.card_header>
          <.card_title class="text-lg">
            Step {@step.number} of 20: {@step.name}
          </.card_title>
          <.card_description>
            {@step.reason} Koba does not check the earlier steps one by one.
          </.card_description>
        </.card_header>
        <.card_content class="space-y-4">
          <.progress value={@step.number * 5} class="h-2" aria-label="Steps" />
          <ol id="steps" class="grid gap-x-6 gap-y-1 text-sm sm:grid-cols-2 lg:grid-cols-4">
            <li
              :for={{number, name} <- Koba.Tickets.Progress.steps()}
              aria-current={number == @step.number && "step"}
              class={[
                "flex items-center gap-2",
                number == @step.number && "font-semibold",
                number > @step.number && "text-muted-foreground"
              ]}
            >
              <.lucide name={
                cond do
                  number < @step.number -> "lucide-check"
                  number == @step.number -> "lucide-circle-dot"
                  true -> "lucide-circle"
                end
              } />
              {number}. {name}
            </li>
          </ol>
        </.card_content>
      </.card>

      <.card>
        <.card_header>
          <.card_title class="text-lg">Evidence</.card_title>
          <.card_description>
            Rule: <code>{@finding.rule}</code>
            <span :if={@finding.since}>
              · Since {Calendar.strftime(@finding.since, "%Y-%m-%d")}
            </span>
          </.card_description>
        </.card_header>
        <.card_content class="space-y-4">
          <p :if={@finding.missing_releases != []}>
            Missing releases: {Enum.join(@finding.missing_releases, ", ")}
          </p>
          <blockquote :if={@finding.quote} class="border-l-2 pl-4 italic">
            {@finding.quote}
          </blockquote>
          <p :if={!@finding.quote} class="text-sm text-muted-foreground">
            No text supports a state for this ticket.
          </p>
          <a
            :if={@finding.source_url}
            href={@finding.source_url}
            class={button_variant(%{variant: "link", size: "sm"}) <> " px-0!"}
          >
            Source
          </a>
        </.card_content>
      </.card>

      <.card id="pull-requests">
        <.card_header>
          <.card_title class="text-lg">Pull requests ({length(@ticket.pulls)})</.card_title>
          <.card_description :if={@ticket.pulls == []}>
            No open pull request, and none merged in the last 90 days, has the number of this ticket.
          </.card_description>
          <.card_description :if={@ticket.pulls != []}>
            From the links in the tracker, the branch names, and the titles.
            <span :if={@ticket.place && @ticket.place.from == :pulls}>
              The slowest merged part is {Flow.text(@ticket.place)}.
            </span>
            <span :if={@ticket.fetched_at}>
              The clone was last fetched on {Calendar.strftime(
                @ticket.fetched_at,
                "%Y-%m-%d"
              )}.
            </span>
          </.card_description>
        </.card_header>
        <.card_content :if={@ticket.pulls != []}>
          <ul class="divide-y">
            <li
              :for={pull <- @ticket.pulls}
              data-pull={"#{pull.repository}##{pull.number}"}
              class="space-y-1 py-3 text-sm first:pt-0 last:pb-0"
            >
              <a href={pull.url} class="font-medium underline-offset-4 hover:underline">
                {pull.repository} #{pull.number} {pull.title}
              </a>
              <p class="flex flex-wrap items-center gap-x-2">
                <.pull_state state={pull.state} />
                <span :if={pull.reasons != []}>{Enum.join(pull.reasons, ", ")}</span>
                <span :if={pull.base} class="text-muted-foreground">
                  {if pull.state == :merged, do: "merged into", else: "goes to"}
                  <code>{pull.base}</code>
                  · {if pull.state == :merged, do: "on", else: "last update"} {Calendar.strftime(
                    pull.at,
                    "%Y-%m-%d"
                  )}
                </span>
                <.badge :if={pull.place} variant="secondary" data-stage={pull.place.kind}>
                  now {Flow.text(pull.place)}
                </.badge>
              </p>
            </li>
          </ul>
        </.card_content>
      </.card>

      <.card>
        <.card_header>
          <.card_title class="text-lg">Work on this computer</.card_title>
          <.card_description>
            <span :if={@ticket.work == []}>No worktree or branch has the number of this ticket.</span>
            <span :if={@ticket.work != []}>
              Compared with the merged pull requests, and with the branches of the server as this
              computer last fetched them{@ticket.fetched_at &&
                Calendar.strftime(@ticket.fetched_at, " on %Y-%m-%d")}.
            </span>
          </.card_description>
        </.card_header>
        <.card_content :if={@ticket.work != []}>
          <ul class="divide-y">
            <li :for={work <- @ticket.work} class="space-y-1 py-3 first:pt-0 last:pb-0">
              <.local_work work={[work]} />
              <p :if={work["branch"]} class="text-sm">Branch: <code>{work["branch"]}</code></p>
              <p :if={work["folder"]} class="text-sm">Folder: <code>{work["folder"]}</code></p>
            </li>
          </ul>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
