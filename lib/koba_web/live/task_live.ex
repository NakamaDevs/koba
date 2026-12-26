defmodule KobaWeb.TaskLive do
  @moduledoc "The workflow of one task, with the state of each step and its last runs."
  use KobaWeb, :live_view

  alias Koba.{Tasks, Workspace}
  alias Koba.Tasks.{Lanes, Publisher, Trace, Watch}
  alias KobaWeb.Refresh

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
           log: nil,
           confirm: nil,
           open_spans: MapSet.new(),
           open_items: MapSet.new()
         )}
    end
  end

  @impl true
  def handle_params(params, _uri, socket),
    do:
      {:noreply,
       socket
       |> assign(
         selected: params["run"],
         log: nil,
         confirm: nil,
         open_spans: MapSet.new(),
         open_items: MapSet.new()
       )
       |> load()}

  @impl true
  def handle_event("run", _params, socket) do
    case Tasks.start(socket.assigns.task) do
      {:ok, :started} ->
        {:noreply, push_patch(socket, to: ~p"/tasks/#{socket.assigns.task["id"]}")}

      {:ok, :queued} ->
        {:noreply, load(socket)}

      {:error, message} ->
        {:noreply, put_flash(socket, :error, message)}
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

  # A message to Discord needs one more answer.
  def handle_event("step", %{"key" => "publish"} = params, socket) do
    items = chosen_items(socket, params)
    {:noreply, assign(socket, confirm: if(items != [], do: Enum.map(items, & &1.id)))}
  end

  def handle_event("step", %{"key" => key} = params, socket) when key in ["checks", "report"],
    do: {:noreply, start_step(socket, key, chosen_items(socket, params))}

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, confirm: nil)}

  def handle_event(event, _params, %{assigns: %{confirm: ids}} = socket)
      when event in ["publish", "dry-run"] and is_list(ids) do
    items = ready(socket.assigns.run, ids)
    socket = assign(socket, confirm: nil)

    # The message of a dry run is the result, so the page opens it.
    socket =
      if event == "dry-run",
        do: update(socket, :open_items, &MapSet.union(&1, MapSet.new(items, fn i -> i.id end))),
        else: socket

    {:noreply, start_step(socket, event, items)}
  end

  def handle_event("dry-run", _params, socket), do: {:noreply, socket}
  def handle_event("publish", _params, socket), do: {:noreply, socket}

  def handle_event("unqueue", %{"number" => number}, socket) do
    Tasks.remove(String.to_integer(number))
    {:noreply, load(socket)}
  end

  def handle_event("open-span", %{"id" => id}, socket),
    do: {:noreply, update(socket, :open_spans, &flip(&1, String.to_integer(id)))}

  def handle_event("open-all", _params, socket) do
    all = for {_, span} <- socket.assigns.trace, into: MapSet.new(), do: span.id
    open = if socket.assigns.open_spans == all, do: MapSet.new(), else: all
    {:noreply, assign(socket, open_spans: open)}
  end

  def handle_event("open-item", %{"id" => id}, socket),
    do: {:noreply, update(socket, :open_items, &flip(&1, String.to_integer(id)))}

  def handle_event("dismiss", %{"id" => id}, socket) do
    Watch.dismiss(id)
    {:noreply, load(socket)}
  end

  @impl true
  def handle_info({:task_changed, _}, socket), do: {:noreply, Refresh.soon(socket, &load/1)}
  def handle_info(:refresh, socket), do: {:noreply, Refresh.due(socket, &load/1)}

  def handle_info(:workspace_observed, socket) do
    task = Tasks.find(socket.assigns.task["id"]) || socket.assigns.task
    {:noreply, socket |> assign(task: task) |> load()}
  end

  defp chosen_items(%{assigns: %{run: nil}}, _params), do: []

  defp chosen_items(%{assigns: %{run: run}}, %{"key" => key, "item" => id}),
    do: Enum.filter(run.items, &(to_string(&1.id) == id and Tasks.can_run?(&1, key)))

  defp chosen_items(%{assigns: %{run: run}}, %{"key" => key}), do: Tasks.left(run, key)

  defp flip(set, id),
    do: if(id in set, do: MapSet.delete(set, id), else: MapSet.put(set, id))

  # The rows of the trace that the page shows: the top ones, the parts of an open row, and all
  # that runs now. Each has the number of its parts and of the errors in them.
  defp rows(trace, open) do
    trace
    |> Enum.reverse()
    |> Enum.map_reduce(%{}, fn {depth, span}, below ->
      {parts, errors} = Map.get(below, depth + 1, {0, 0})
      {n, e} = Map.get(below, depth, {0, 0})
      e = e + errors + if(span.state == "failed", do: 1, else: 0)
      below = below |> Map.delete(depth + 1) |> Map.put(depth, {n + 1, e})
      {%{depth: depth, span: span, parts: parts, errors: errors}, below}
    end)
    |> elem(0)
    |> Enum.reverse()
    |> Enum.reduce({[], 0}, fn %{depth: depth, span: span} = row, {rows, shown} ->
      # `shown` is the deepest level that the open rows above allow.
      cond do
        depth <= shown -> {[row | rows], if(span.id in open, do: depth + 1, else: depth)}
        span.state == "running" -> {[row | rows], shown}
        true -> {rows, shown}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp start_step(socket, _key, []), do: put_flash(socket, :error, "There is no project to run")

  defp start_step(%{assigns: %{task: task, run: run}} = socket, key, items) do
    case Tasks.start_step(task, run, key, items) do
      {:ok, _} -> load(socket)
      {:error, message} -> put_flash(socket, :error, message)
    end
  end

  # The projects that wait for the confirmation, with their threads.
  defp waiting(run, ids) do
    config = Workspace.config()

    for item <- run.items, item.id in ids do
      thread = Publisher.thread(config, item.name)
      {item, thread && Publisher.link(config, thread)}
    end
  end

  defp ready(run, ids), do: for({item, link} when link != nil <- waiting(run, ids), do: item)

  defp step_button?(task, run, key),
    do:
      run != nil and run.finished_at != nil and not Tasks.read?(task) and key != "projects" and
        Tasks.left(run, key) != []

  # "Run" is for the projects that did not do the step, and "Run again" is for all.
  defp step_button(run, key) do
    left = Tasks.left(run, key)
    again? = Enum.all?(left, &(Tasks.item_state(&1, key, run) in ["done", "problem"]))
    verb = if key == "publish", do: "Publish", else: if(again?, do: "Run again", else: "Run")
    "#{verb} for #{plural(length(left), "project")}"
  end

  defp by_hand(item, key) do
    case item.steps[key] do
      %{"by_hand" => at, "before" => before} = step ->
        {:ok, at, _} = DateTime.from_iso8601(at)
        name = if step["state"] == "tried", do: "Dry run", else: "By hand"
        before = if before == "tried", do: "dry run", else: before
        "#{name}, #{local_time(at)}. Before: #{before}."

      _ ->
        nil
    end
  end

  defp load(%{assigns: %{task: task, selected: selected}} = socket) do
    {runs, count} = Tasks.history(task["id"], max(socket.assigns.limit, @charted))
    paused? = Tasks.paused?(task["id"])
    run = chosen(task, runs, selected)
    trace = if run, do: Trace.tree(run.id), else: []
    now = DateTime.utc_now()

    assign(socket,
      runs: runs,
      count: count,
      alerts: Enum.filter(Watch.open_alerts(), &(&1.task_id == task["id"])),
      chart: duration_chart(runs),
      metrics: Tasks.check_metrics(task["id"]),
      trace: trace,
      frames: frames(trace, now),
      now: now,
      run: run,
      paused?: paused?,
      queue: Enum.filter(Tasks.queue(), &(&1.task["id"] == task["id"])),
      lanes: if(run && run.state == "running" && !Tasks.read?(task), do: Lanes.status()),
      publish_problem: Publisher.problem(Workspace.config()),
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

  # The start and the length of the time that each span is a part of. A step by hand can be
  # hours after its run, so it has its own time.
  defp frames(trace, now) do
    trace
    |> Enum.chunk_while(
      [],
      fn
        {0, %{kind: "manual"}} = row, rows -> {:cont, rows, [row]}
        row, rows -> {:cont, [row | rows]}
      end,
      &{:cont, &1, []}
    )
    |> Enum.reject(&(&1 == []))
    |> Enum.flat_map(fn rows ->
      first = rows |> Enum.map(fn {_, s} -> s.started_at end) |> Enum.min(DateTime)
      last = rows |> Enum.map(fn {_, s} -> s.finished_at || now end) |> Enum.max(DateTime)
      frame = {first, max(DateTime.diff(last, first, :millisecond), 1)}
      for {_, span} <- rows, do: {span.id, frame}
    end)
    |> Map.new()
  end

  # The place of a span in its frame, in percent.
  defp place(span, frames, now) do
    {first, whole} = Map.fetch!(frames, span.id)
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

  defp discord_link(item, "publish") do
    case item.steps["publish"] do
      %{"state" => "done", "text" => "https://" <> _ = link} -> link
      _ -> nil
    end
  end

  defp discord_link(_item, _key), do: nil

  defp running?(runs), do: Enum.any?(runs, &(&1.state == "running"))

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
    <Layouts.app flash={@flash} work={@work}>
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
            :if={@run && @run.state == "running" && !Tasks.read?(@task)}
            id="stop"
            variant="destructive"
            phx-click="stop"
          >
            <.lucide name="lucide-square" class="mr-1.5 size-4" /> Stop
          </.button>
          <.button
            :if={!running?(@runs) or !Tasks.read?(@task)}
            id="run"
            phx-click="run"
            disabled={@queue != []}
          >
            <.lucide name="lucide-play" class="mr-1.5 size-4" />
            {if running?(@runs), do: "Run after this one", else: "Run now"}
          </.button>
        </div>
      </div>

      <.task_alerts alerts={@alerts} />
      <.task_queue queue={@queue} lanes={@lanes} />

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
            <.lucide name="lucide-circle-exclamation-point" />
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
                <p
                  :if={step.by_hand > 0}
                  data-by-hand
                  class="flex items-center gap-1 text-xs text-muted-foreground"
                >
                  <.lucide name="lucide-hand" class="size-3.5" />
                  By hand for {step.by_hand} of {plural(step.total, "project")}
                </p>
                <.button
                  :if={step_button?(@task, @run, step.key)}
                  id={"run-step-" <> step.key}
                  variant="outline"
                  size="sm"
                  phx-click="step"
                  phx-value-key={step.key}
                >
                  <.lucide name="lucide-play" class="mr-1.5 size-3.5" /> {step_button(@run, step.key)}
                </.button>
              </div>
            </li>
          </ol>

          <div :if={@confirm} id="confirm" class="space-y-3 rounded-lg border border-amber-500/60 p-4">
            <p class="text-sm font-medium">
              Send {if length(@confirm) == 1, do: "this report", else: "these reports"} to Discord?
            </p>
            <.alert :if={@publish_problem} id="publish-problem" variant="destructive">
              <.lucide name="lucide-circle-exclamation-point" />
              <.alert_title>{@publish_problem}.</.alert_title>
            </.alert>
            <ul class="space-y-1 text-sm">
              <li :for={{item, link} <- waiting(@run, @confirm)} data-confirm={item.name}>
                {item.name}:
                <a
                  :if={link}
                  href={link}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="underline underline-offset-4"
                >its thread</a>
                <span :if={!link} class="text-muted-foreground">
                  no thread in koba.json, so Koba does not send it
                </span>
              </li>
            </ul>
            <div class="flex gap-2">
              <.button
                id="publish"
                size="sm"
                phx-click="publish"
                disabled={@publish_problem != nil or ready(@run, @confirm) == []}
              >
                <.lucide name="lucide-send" class="mr-1.5 size-3.5" />
                Send {plural(length(ready(@run, @confirm)), "message")}
              </.button>
              <.button
                id="dry-run"
                size="sm"
                variant="outline"
                phx-click="dry-run"
                disabled={@publish_problem != nil or ready(@run, @confirm) == []}
              >
                <.lucide name="lucide-flask-conical" class="mr-1.5 size-3.5" /> Dry run, send nothing
              </.button>
              <.button id="cancel" size="sm" variant="outline" phx-click="cancel">Cancel</.button>
            </div>
          </div>
        </.card_content>
      </.card>

      <.card :if={@trace != []} id="trace">
        <.card_header>
          <.card_title class="text-lg">Trace and logs</.card_title>
          <.card_description>
            Each piece of work, with its start and its time. Open a project to see its parts, and a
            part to read its log. Gray is time in a queue.
          </.card_description>
          <button
            id="open-all"
            type="button"
            phx-click="open-all"
            class="self-start text-xs font-medium underline-offset-4 hover:underline"
          >
            {if MapSet.size(@open_spans) >= length(@trace), do: "Close all", else: "Open all"}
          </button>
        </.card_header>
        <.card_content class="space-y-4">
          <dl class="flex flex-wrap gap-x-8 gap-y-2">
            <div :for={{name, value} <- facts(@run, @trace, @now)} data-fact={name}>
              <dt class="text-xs text-muted-foreground">{name}</dt>
              <dd class="text-sm font-medium tabular-nums">{value}</dd>
            </div>
          </dl>
          <ul class="max-h-[40rem] overflow-y-auto">
            <li
              :for={
                %{span: span, depth: depth, parts: parts, errors: errors} <- rows(@trace, @open_spans)
              }
              id={"span-#{span.id}"}
              data-span={span.kind}
            >
              <button
                type="button"
                phx-click={if parts > 0, do: "open-span", else: "log"}
                phx-value-id={span.id}
                aria-expanded={
                  to_string(span.id in @open_spans or (@log != nil and @log.id == span.id))
                }
                class="grid w-full grid-cols-[minmax(0,1fr)_5rem] items-center gap-x-3 rounded-md px-2 py-1 text-left text-sm hover:bg-accent md:grid-cols-[minmax(0,2fr)_8rem_minmax(0,3fr)_5rem]"
              >
                <span class="truncate" style={"padding-left: #{depth * 1.25}rem"}>
                  <.lucide
                    :if={parts > 0}
                    name={
                      if span.id in @open_spans,
                        do: "lucide-chevron-down",
                        else: "lucide-chevron-right"
                    }
                    class="mr-1 inline-block size-3.5 align-[-2px] text-muted-foreground"
                  />{span.name}
                  <span
                    :if={errors > 0 and span.id not in @open_spans}
                    class="ml-1 text-xs text-red-700 dark:text-red-400"
                  >{plural(errors, "error")}</span>
                </span>
                <.task_state state={span.state} class="max-md:hidden" />
                <span class="relative h-2 rounded bg-muted max-md:hidden">
                  <span
                    class={[
                      "absolute inset-y-0 rounded",
                      cond do
                        span.state == "failed" -> "bg-red-600"
                        span.kind == "queue" -> "bg-stone-400"
                        true -> "bg-blue-500"
                      end
                    ]}
                    style={place(span, @frames, @now)}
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
                    <a
                      :if={link = discord_link(item, key)}
                      href={link}
                      target="_blank"
                      rel="noopener noreferrer"
                      class="underline underline-offset-4"
                    >Open the thread</a>
                    {if !discord_link(item, key), do: get_in(item.steps, [key, "text"])}
                  </p>
                  <p :if={by_hand(item, key)} data-by-hand class="text-xs text-muted-foreground">
                    {by_hand(item, key)}
                  </p>
                  <button
                    :if={@run.finished_at != nil and Tasks.can_run?(item, key)}
                    type="button"
                    phx-click="step"
                    phx-value-key={key}
                    phx-value-item={item.id}
                    aria-label={"#{name}: run for #{item.name}"}
                    class="mt-1 inline-flex items-center gap-1 text-xs font-medium underline-offset-4 hover:underline disabled:opacity-50"
                  >
                    <.lucide name="lucide-play" class="size-3" />
                    {if key == "publish", do: "Publish", else: "Run"}
                  </button>
                </div>
              </div>
              <div :if={more?(item)} id={"more-#{item.id}"}>
                <button
                  type="button"
                  phx-click="open-item"
                  phx-value-id={item.id}
                  aria-expanded={to_string(item.id in @open_items)}
                  class="mt-2 inline-flex items-center gap-1 text-sm font-medium"
                >
                  <.lucide
                    name={
                      if item.id in @open_items,
                        do: "lucide-chevron-down",
                        else: "lucide-chevron-right"
                    }
                    class="size-4"
                  />
                  {if item.report, do: "Report and checks", else: "Checks"}
                </button>
                <div :if={item.id in @open_items} class="mt-3 space-y-4">
                  <div :if={preview = item.steps["publish"]["preview"]} data-preview>
                    <.code_block
                      title="The message of the dry run. Koba did not send it"
                      text={preview}
                    />
                  </div>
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
              </div>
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
