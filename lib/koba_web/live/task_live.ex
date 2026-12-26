defmodule KobaWeb.TaskLive do
  @moduledoc "The workflow of one task, with the state of each step and its last runs."
  use KobaWeb, :live_view

  alias Koba.{Tasks, Workspace}
  alias Koba.Tasks.{Trace, Watch}

  @item_steps [{"checks", "Checks"}, {"report", "Report"}, {"publish", "Discord"}]

  @shown 20
  @charted 30

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    if connected?(socket) do
      Tasks.subscribe()
      Workspace.subscribe()
    end

    case Tasks.find(id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "Koba has no task with this name")
         |> push_navigate(to: ~p"/tasks")}

      task ->
        {:ok,
         assign(socket,
           task: task,
           page_title: task["name"],
           item_steps: @item_steps,
           limit: @shown,
           log: nil
         )}
    end
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, socket |> assign(selected: params["run"], log: nil) |> load()}

  @impl true
  def handle_event("run", _params, socket) do
    case Tasks.start(socket.assigns.task) do
      :ok -> {:noreply, push_patch(socket, to: ~p"/tasks/#{socket.assigns.task["id"]}")}
      {:error, message} -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("stop", _params, socket) do
    case Tasks.stop(socket.assigns.run.id) do
      :ok -> {:noreply, socket}
      {:error, message} -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("pause", _params, socket) do
    %{task: task, paused?: paused?} = socket.assigns
    if !Tasks.read?(task), do: Tasks.pause(task, !paused?)
    {:noreply, load(socket)}
  end

  def handle_event("more", _params, socket),
    do: {:noreply, socket |> update(:limit, &(&1 + 100)) |> load()}

  def handle_event("log", %{"id" => id}, %{assigns: %{log: log}} = socket) do
    id = String.to_integer(id)
    open = if match?(%{id: ^id}, log), do: nil, else: %{id: id}
    {:noreply, socket |> assign(log: open) |> read_log()}
  end

  def handle_event("dismiss", %{"id" => id}, socket) do
    Watch.dismiss(id)
    {:noreply, load(socket)}
  end

  @impl true
  def handle_info({:task_changed, _}, socket), do: {:noreply, load(socket)}

  def handle_info(:workspace_observed, socket) do
    task = Tasks.find(socket.assigns.task["id"]) || socket.assigns.task
    {:noreply, socket |> assign(task: task) |> load()}
  end

  defp load(%{assigns: %{task: task, selected: selected}} = socket) do
    {runs, count} = Tasks.history(task["id"], max(socket.assigns.limit, @charted))
    paused? = Tasks.paused?(task["id"])
    run = chosen(task, runs, selected)

    assign(socket,
      runs: runs,
      count: count,
      alerts: Enum.filter(Watch.open_alerts(), &(&1.task_id == task["id"])),
      chart: duration_chart(runs),
      metrics: Tasks.check_metrics(task["id"]),
      trace: if(run, do: Trace.tree(run.id), else: []),
      now: DateTime.utc_now(),
      run: run,
      paused?: paused?,
      next: Tasks.next(task, List.first(runs), paused?),
      steps: Tasks.progress(task, run)
    )
    |> read_log()
  end

  defp chosen(task, runs, selected) do
    id =
      case Integer.parse(to_string(selected)) do
        {id, ""} when id in 1..9_000_000_000 -> id
        _ -> nil
      end

    (id && Tasks.get_run(task["id"], id)) ||
      (runs != [] && Tasks.get_run(task["id"], hd(runs).id)) || nil
  end

  defp read_log(%{assigns: %{log: %{id: id}, run: %{id: run_id}}} = socket),
    do: assign(socket, log: %{id: id, text: Trace.log(id, run_id)})

  defp read_log(socket), do: socket

  # The runs of the chart, the oldest first, with their height.
  defp duration_chart(runs) do
    bars =
      for run <- runs |> Enum.take(@charted) |> Enum.reverse(),
          run.finished_at,
          do: {run, DateTime.diff(run.finished_at, run.started_at)}

    longest = bars |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end) |> max(1)
    usual = Watch.median(for {%{state: "done"}, seconds} <- bars, do: seconds)
    %{bars: bars, longest: longest, usual: usual}
  end

  # The place of a span in the time of its run, in percent.
  defp place(span, trace, now) do
    starts = for {_, s} <- trace, do: s.started_at
    first = Enum.min(starts, DateTime)
    ends = for {_, s} <- trace, do: s.finished_at || now
    whole = max(DateTime.diff(Enum.max(ends, DateTime), first, :millisecond), 1)
    left = DateTime.diff(span.started_at, first, :millisecond) * 100 / whole
    width = Trace.seconds(span, now) * 100_000 / whole
    "left: #{Float.round(left, 2)}%; width: #{Float.round(max(width, 0.4), 2)}%"
  end

  defp facts(run, trace, now) do
    sum = fn key -> trace |> Enum.map(fn {_, s} -> s.attributes[key] || 0 end) |> Enum.sum() end
    tokens = {sum.("input tokens"), sum.("output tokens")}

    [
      {"Time", Tasks.time_text(DateTime.diff(run.finished_at || now, run.started_at))},
      {"Pieces of work", length(trace)},
      {"Errors", Enum.count(trace, fn {_, s} -> s.state == "failed" end)}
    ] ++
      if tokens == {0, 0} do
        []
      else
        [
          {"Tokens in and out", "#{elem(tokens, 0)} / #{elem(tokens, 1)}"},
          {"Cost at API prices",
           "$#{:erlang.float_to_binary(sum.("cost in USD") / 1, decimals: 2)}"}
        ]
      end
  end

  defp running?(runs), do: match?([%{state: "running"} | _], runs)

  defp duration(%{finished_at: nil}), do: "not finished"

  defp duration(run), do: Tasks.time_text(DateTime.diff(run.finished_at, run.started_at))

  defp trigger("manual"), do: "by hand"
  defp trigger(_), do: "by its schedule"

  # Runs of an older Koba have no code.
  defp checks(item) do
    for repository <- item.checks,
        result <- repository["results"] || [],
        do: Map.put(result, "repository", repository["repository"])
  end

  # A step that was open when its run ended has the state of the run.
  defp check_state(%{"state" => state}, _run) when state not in ["running", "waiting"],
    do: check_state(state)

  defp check_state(%{"state" => state}, %{state: "running"}), do: state
  defp check_state(%{"state" => "running"}, run), do: run.state
  defp check_state(_check, _run), do: "skipped"
  defp check_state("passed"), do: "done"
  defp check_state(state), do: state

  defp check_errors(item), do: Enum.filter(item.checks, & &1["error"])

  defp more?(item), do: item.report || checks(item) != [] || check_errors(item) != []

  attr :title, :string, required: true
  attr :text, :string, required: true

  defp code_block(assigns) do
    ~H"""
    <div class="mt-3 space-y-1">
      <p class="text-xs text-muted-foreground">{@title}</p>
      <pre class="max-h-72 overflow-auto rounded-lg bg-muted p-3 text-xs" phx-no-format>{@text}</pre>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="flex flex-wrap items-start justify-between gap-4">
        <div class="max-w-2xl space-y-1">
          <.link
            navigate={~p"/tasks"}
            class="inline-flex items-center gap-1 text-sm text-muted-foreground hover:text-foreground"
          >
            <.lucide name="lucide-arrow-left" class="size-3.5" /> Tasks
          </.link>
          <h1 class="text-2xl font-semibold tracking-tight">{@task["name"]}</h1>
          <p class="text-sm text-muted-foreground">{Tasks.about(@task)}</p>
          <p id="schedule" class="text-sm">
            {Tasks.schedule_text(@task)}. {if @paused?,
              do: "Paused.",
              else: "Next time: #{local_time(@next)}."}
          </p>
        </div>
        <div class="flex gap-2">
          <.button :if={!Tasks.read?(@task)} id="pause" variant="outline" phx-click="pause">
            <.lucide
              name={if @paused?, do: "lucide-calendar-check", else: "lucide-pause"}
              class="mr-1.5 size-4"
            /> {if @paused?, do: "Turn on the schedule", else: "Pause the schedule"}
          </.button>
          <.button
            :if={running?(@runs) and !Tasks.read?(@task) and @run.state == "running"}
            id="stop"
            variant="destructive"
            phx-click="stop"
          >
            <.lucide name="lucide-square" class="mr-1.5 size-4" /> Stop
          </.button>
          <.button :if={!running?(@runs)} id="run" phx-click="run">
            <.lucide name="lucide-play" class="mr-1.5 size-4" /> Run now
          </.button>
        </div>
      </div>

      <.task_alerts alerts={@alerts} />

      <.card id="workflow">
        <.card_header>
          <.card_title class="flex flex-wrap items-center gap-3 text-lg">
            Workflow <.task_state :if={@run} state={@run.state} />
          </.card_title>
          <.card_description>
            <%= if @run do %>
              Run of {local_time(@run.started_at)}, started {trigger(@run.trigger)}, {duration(@run)}.
            <% else %>
              No run yet. These are its steps.
            <% end %>
          </.card_description>
        </.card_header>
        <.card_content class="space-y-6">
          <.alert :if={@run && @run.error} id="run-error" variant="destructive">
            <.lucide name="lucide-circle-alert" />
            <.alert_title>{@run.error}</.alert_title>
          </.alert>

          <ol class="flex flex-col gap-2 md:flex-row md:items-stretch">
            <li
              :for={{step, index} <- Enum.with_index(@steps, 1)}
              id={"step-" <> step.key}
              data-state={step.state}
              aria-current={step.state == "running" && "step"}
              class="flex flex-1 flex-col items-center gap-2 md:flex-row"
            >
              <.lucide
                :if={index > 1}
                name="lucide-chevron-right"
                class="size-4 shrink-0 rotate-90 text-muted-foreground md:rotate-0"
              />
              <div class={[
                "h-full w-full space-y-2 rounded-lg border p-4 transition-colors",
                step.state == "running" && "border-blue-500 bg-blue-50 dark:bg-blue-950/40"
              ]}>
                <p class="text-xs text-muted-foreground">Step {index}</p>
                <p class="text-sm font-medium">{step.name}</p>
                <.task_state state={step.state} />
                <div :if={step.total > 0} class="space-y-1">
                  <.progress
                    value={div(step.finished * 100, step.total)}
                    class="h-1.5"
                    aria-label={step.name}
                  />
                  <p class="text-xs text-muted-foreground">
                    {step.finished} of {plural(step.total, "project")}
                  </p>
                </div>
                <p :if={step.text} class="text-xs break-words text-muted-foreground">{step.text}</p>
              </div>
            </li>
          </ol>
        </.card_content>
      </.card>

      <.card :if={@trace != []} id="trace">
        <.card_header>
          <.card_title class="text-lg">Trace and logs</.card_title>
          <.card_description>
            Each piece of work, with its start and its time. Open one to read its log.
          </.card_description>
        </.card_header>
        <.card_content class="space-y-4">
          <dl class="flex flex-wrap gap-x-8 gap-y-2">
            <div :for={{name, value} <- facts(@run, @trace, @now)} data-fact={name}>
              <dt class="text-xs text-muted-foreground">{name}</dt>
              <dd class="text-sm font-medium tabular-nums">{value}</dd>
            </div>
          </dl>
          <ul class="max-h-[40rem] overflow-y-auto">
            <li :for={{depth, span} <- @trace} id={"span-#{span.id}"} data-span={span.kind}>
              <button
                type="button"
                phx-click="log"
                phx-value-id={span.id}
                aria-expanded={to_string(@log != nil and @log.id == span.id)}
                class="grid w-full grid-cols-[minmax(0,1fr)_5rem] items-center gap-x-3 rounded-md px-2 py-1 text-left text-sm hover:bg-accent md:grid-cols-[minmax(0,2fr)_8rem_minmax(0,3fr)_5rem]"
              >
                <span class="truncate" style={"padding-left: #{depth * 1.25}rem"}>{span.name}</span>
                <.task_state state={span.state} class="max-md:hidden" />
                <span class="relative h-2 rounded bg-muted max-md:hidden">
                  <span
                    class={[
                      "absolute inset-y-0 rounded",
                      if(span.state == "failed", do: "bg-red-600", else: "bg-blue-500")
                    ]}
                    style={place(span, @trace, @now)}
                  ></span>
                </span>
                <span class="text-right text-xs tabular-nums text-muted-foreground">
                  {Tasks.time_text(Trace.seconds(span, @now))}
                </span>
              </button>
              <div :if={@log && @log.id == span.id} data-log class="space-y-2 px-2 pb-3">
                <p class="text-xs text-muted-foreground">
                  Started {local_time(span.started_at)}<span :for={{name, value} <- span.attributes}>, {name}: {value}</span>
                </p>
                <pre
                  :if={@log.text not in [nil, ""]}
                  class="max-h-96 overflow-auto rounded-lg bg-muted p-3 text-xs"
                  phx-no-format
                >{@log.text}</pre>
                <p :if={@log.text in [nil, ""]} class="text-sm text-muted-foreground">
                  {if span.state == "running",
                    do: "It wrote nothing until now.",
                    else: "This work wrote no log."}
                </p>
              </div>
            </li>
          </ul>
        </.card_content>
      </.card>

      <.card :if={@chart.bars != []} id="metrics">
        <.card_header>
          <.card_title class="text-lg">Metrics</.card_title>
          <.card_description>
            The time of the last {plural(length(@chart.bars), "run")}. The longest took {Tasks.time_text(
              @chart.longest
            )}<span :if={@chart.usual}>, and a good run usually takes {Tasks.time_text(@chart.usual)}</span>.
            A red bar with a cross is an error.
          </.card_description>
        </.card_header>
        <.card_content class="space-y-6">
          <div class="relative flex h-36 items-end gap-0.5 border-b">
            <div
              :if={@chart.usual}
              class="pointer-events-none absolute inset-x-0 border-t border-dashed border-muted-foreground/60"
              style={"bottom: #{@chart.usual * 85 / @chart.longest}%"}
            >
            </div>
            <.link
              :for={{run, seconds} <- @chart.bars}
              patch={~p"/tasks/#{@task["id"]}?#{[run: run.id]}"}
              data-bar={run.state}
              aria-label={"#{local_time(run.started_at)}, #{run.state}, #{Tasks.time_text(seconds)}"}
              class="group relative flex h-full max-w-6 flex-1 flex-col items-center justify-end"
            >
              <span
                :if={run.state == "failed"}
                class="text-xs leading-4 text-red-700 dark:text-red-400"
              >
                ×
              </span>
              <span
                class={[
                  "w-full rounded-t transition-opacity group-hover:opacity-70",
                  case run.state do
                    "done" -> "bg-blue-500"
                    "failed" -> "bg-red-600"
                    _ -> "bg-stone-400"
                  end
                ]}
                style={"height: max(2px, #{seconds * 85 / @chart.longest}%)"}
              ></span>
              <span class="pointer-events-none absolute bottom-full z-10 hidden rounded-md border bg-popover px-2 py-1 text-xs whitespace-nowrap text-popover-foreground shadow-sm group-hover:block group-focus-visible:block">
                {local_time(run.started_at)}: {Tasks.time_text(seconds)}, {run.state}
              </span>
            </.link>
          </div>
          <.table :if={@metrics != []} id="check-metrics">
            <.table_header>
              <.table_row>
                <.table_head>Check</.table_head>
                <.table_head>Last result</.table_head>
                <.table_head class="text-right">Last time</.table_head>
                <.table_head class="text-right">Usual time</.table_head>
                <.table_head class="text-right">Failures</.table_head>
              </.table_row>
            </.table_header>
            <.table_body>
              <.table_row :for={check <- @metrics} data-metric={check.subject}>
                <.table_cell class="min-w-48">{check.subject}</.table_cell>
                <.table_cell><.task_state state={check.state} /></.table_cell>
                <.table_cell class="text-right whitespace-nowrap tabular-nums">
                  {Tasks.time_text(check.last)}
                </.table_cell>
                <.table_cell class="text-right whitespace-nowrap tabular-nums">
                  {Tasks.time_text(check.usual)}
                </.table_cell>
                <.table_cell class="text-right whitespace-nowrap tabular-nums">
                  {check.failed} of {check.count}
                </.table_cell>
              </.table_row>
            </.table_body>
          </.table>
        </.card_content>
      </.card>

      <.card id="code">
        <.card_header>
          <.card_title class="text-lg">What each step does</.card_title>
          <.card_description>
            The code of each step. The checks of a project are in its repository: see <.link
              navigate={~p"/repository-tasks?q=checks"}
              class="underline underline-offset-4"
            >all tasks</.link>.
          </.card_description>
        </.card_header>
        <.card_content class="space-y-3">
          <details
            :for={{key, name} <- Tasks.steps(@task)}
            id={"code-" <> key}
            phx-mounted={JS.ignore_attributes("open")}
            class="rounded-lg border p-3"
          >
            <summary class="cursor-pointer text-sm font-medium">{name}</summary>
            <.code_block :if={text = Tasks.code(@task, key)} title="Code" text={text} />
            <p class="mt-3 text-sm">
              <a
                href={"https://github.com/NakamaDevs/koba/blob/main/" <> Tasks.source(key)}
                target="_blank"
                rel="noopener noreferrer"
                class="font-mono text-xs underline underline-offset-4"
              >{Tasks.source(key)}</a>
            </p>
          </details>
        </.card_content>
      </.card>

      <.card :if={@run && @run.items != []} id="projects">
        <.card_header>
          <.card_title class="text-lg">Projects ({length(@run.items)})</.card_title>
          <.card_description>
            Open a project to read its report, and the code and the output of each check.
          </.card_description>
        </.card_header>
        <.card_content>
          <ul class="divide-y">
            <li :for={item <- @run.items} id={"item-#{item.id}"} class="py-4 first:pt-0 last:pb-0">
              <div class="grid gap-3 md:grid-cols-4">
                <p class="font-medium">
                  <a
                    :if={item.url}
                    href={item.url}
                    target="_blank"
                    rel="noopener noreferrer"
                    class="underline-offset-4 hover:underline"
                  >{item.name}</a>
                  <span :if={!item.url}>{item.name}</span>
                </p>
                <div :for={{key, name} <- @item_steps} data-step={key}>
                  <p class="text-xs text-muted-foreground">{name}</p>
                  <.task_state state={Tasks.item_state(item, key, @run)} />
                  <p class="text-xs break-words text-muted-foreground">
                    {get_in(item.steps, [key, "text"])}
                  </p>
                </div>
              </div>
              <details
                :if={more?(item)}
                id={"more-#{item.id}"}
                phx-mounted={JS.ignore_attributes("open")}
              >
                <summary class="mt-2 cursor-pointer text-sm font-medium">
                  {if item.report, do: "Report and checks", else: "Checks"}
                </summary>
                <div class="mt-3 space-y-4">
                  <div
                    :if={item.report}
                    data-report
                    class="rounded-lg bg-muted p-4 text-sm whitespace-pre-wrap"
                    phx-no-format
                  >{item.report}</div>
                  <p :for={repository <- check_errors(item)} class="text-sm break-words">
                    <span class="font-medium">{repository["repository"]}:</span>
                    {repository["error"]}
                  </p>
                  <details
                    :for={{check, index} <- Enum.with_index(checks(item))}
                    id={"check-#{item.id}-#{index}"}
                    data-check={check["name"]}
                    open={check["state"] == "failed"}
                    phx-mounted={JS.ignore_attributes("open")}
                    class="rounded-lg border p-3"
                  >
                    <summary class="flex cursor-pointer flex-wrap items-center gap-x-3 text-sm">
                      <span class="font-medium">{check["name"]}</span>
                      <.task_state state={check_state(check, @run)} />
                      <span class="text-muted-foreground">
                        {check["repository"]}<span :if={check["seconds"]}>, {check["seconds"]} s</span>
                      </span>
                    </summary>
                    <.code_block :if={check["code"]} title="Code" text={check["code"]} />
                    <.code_block
                      :if={check["output"] not in [nil, ""]}
                      title="Output"
                      text={check["output"]}
                    />
                  </details>
                </div>
              </details>
            </li>
          </ul>
        </.card_content>
      </.card>

      <.card id="runs">
        <.card_header>
          <.card_title class="text-lg">History</.card_title>
          <.card_description>
            {if @count == 0,
              do: "There is no run yet.",
              else: "Koba keeps every run: #{@count} until now."}
          </.card_description>
        </.card_header>
        <.card_content :if={@runs != []}>
          <ul class="divide-y">
            <li :for={run <- Enum.take(@runs, @limit)}>
              <.link
                id={"run-#{run.id}"}
                patch={~p"/tasks/#{@task["id"]}?#{[run: run.id]}"}
                aria-current={run.id == @run.id && "true"}
                class={[
                  "flex flex-wrap items-center gap-x-6 gap-y-1 rounded-md px-3 py-2 text-sm hover:bg-accent",
                  run.id == @run.id && "bg-accent"
                ]}
              >
                <span class="w-40">{local_time(run.started_at)}</span>
                <.task_state state={run.state} class="w-36" />
                <span class="text-muted-foreground">
                  {trigger(run.trigger)}, {duration(run)}
                </span>
              </.link>
            </li>
          </ul>
          <.button
            :if={@count > @limit}
            id="more-runs"
            variant="outline"
            size="sm"
            phx-click="more"
            class="mt-4"
          >
            Show more
          </.button>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
