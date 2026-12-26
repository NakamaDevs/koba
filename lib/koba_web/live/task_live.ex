defmodule KobaWeb.TaskLive do
  @moduledoc "The workflow of one task, with the state of each step and its last runs."
  use KobaWeb, :live_view

  alias Koba.{Tasks, Workspace}

  @item_steps [{"checks", "Checks"}, {"report", "Report"}, {"publish", "Discord"}]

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
        {:ok, assign(socket, task: task, page_title: task["name"], item_steps: @item_steps)}
    end
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, socket |> assign(selected: params["run"]) |> load()}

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

  @impl true
  def handle_info({:task_changed, _}, socket), do: {:noreply, load(socket)}

  def handle_info(:workspace_observed, socket) do
    task = Tasks.find(socket.assigns.task["id"]) || socket.assigns.task
    {:noreply, socket |> assign(task: task) |> load()}
  end

  defp load(%{assigns: %{task: task, selected: selected}} = socket) do
    runs = Tasks.runs(task["id"])
    paused? = Tasks.paused?(task["id"])
    run = Enum.find(runs, &(to_string(&1.id) == selected)) || List.first(runs)

    assign(socket,
      runs: runs,
      run: run,
      paused?: paused?,
      next: Tasks.next(task, List.first(runs), paused?),
      steps: Tasks.progress(task, run)
    )
  end

  defp running?(runs), do: match?([%{state: "running"} | _], runs)

  defp duration(%{finished_at: nil}), do: "not finished"

  defp duration(run) do
    case DateTime.diff(run.finished_at, run.started_at) do
      seconds when seconds < 60 -> "#{seconds} s"
      seconds -> "#{div(seconds, 60)} min #{rem(seconds, 60)} s"
    end
  end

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
          <.card_title class="text-lg">Last runs</.card_title>
          <.card_description :if={@runs == []}>There is no run yet.</.card_description>
        </.card_header>
        <.card_content :if={@runs != []}>
          <ul class="divide-y">
            <li :for={run <- @runs}>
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
                  {trigger(run.trigger)}, {duration(run)}<span :if={run.items != []}>, {plural(
                    length(run.items),
                    "project"
                  )}</span>
                </span>
              </.link>
            </li>
          </ul>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
