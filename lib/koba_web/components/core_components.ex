defmodule KobaWeb.CoreComponents do
  @moduledoc """
  The components that SaladUI does not have.

  Use a SaladUI component first. It is the LiveView port of shadcn/ui, and each
  page imports all of its components. See `docs/specs/k2-shadcn.md`.
  """
  use Phoenix.Component
  use SaladUI
  use KobaWeb, :verified_routes

  alias Phoenix.LiveView.JS

  @doc """
  Shows a flash message as a shadcn alert.

  ## Examples

      <.flash kind={:info} flash={@flash} />
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"
  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)} id={@id} {@rest}>
      <.alert variant={if @kind == :error, do: "destructive", else: "default"} class="pr-12 shadow-lg">
        <.button
          type="button"
          variant="ghost"
          size="icon"
          class="absolute top-2 right-2 size-7"
          aria-label="Close"
          phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
        >
          <.lucide name="lucide-x" />
        </.button>
        <.lucide
          name={if @kind == :error, do: "lucide-circle-exclamation-point", else: "lucide-info"}
          class="size-5"
        />
        <.alert_title :if={@title}>{@title}</.alert_title>
        <.alert_description>{msg}</.alert_description>
      </.alert>
    </div>
    """
  end

  @doc """
  Shows a Lucide icon, the icon set of shadcn. Write the full class name, because
  Tailwind reads it from the source: `<.lucide name="lucide-user" />`.
  """
  attr :name, :string, required: true
  attr :class, :string, default: nil

  def lucide(assigns) do
    ~H"""
    <span class={[@name, @class]} aria-hidden="true"></span>
    """
  end

  @state_colors %{
    new: "bg-slate-200 text-slate-800 dark:bg-slate-700 dark:text-slate-100",
    clarifying: "bg-violet-100 text-violet-800 dark:bg-violet-950 dark:text-violet-300",
    waiting_answer: "bg-amber-100 text-amber-900 dark:bg-amber-950 dark:text-amber-300",
    building: "bg-blue-100 text-blue-800 dark:bg-blue-950 dark:text-blue-300",
    verifying: "bg-cyan-100 text-cyan-900 dark:bg-cyan-950 dark:text-cyan-300",
    releasing: "bg-fuchsia-100 text-fuchsia-800 dark:bg-fuchsia-950 dark:text-fuchsia-300",
    accepting: "bg-emerald-100 text-emerald-900 dark:bg-emerald-950 dark:text-emerald-300",
    blocked: "bg-red-100 text-red-800 dark:bg-red-950 dark:text-red-300",
    done: "bg-green-700 text-white dark:bg-green-800 dark:text-green-50",
    stale: "bg-stone-300 text-stone-900 dark:bg-stone-600 dark:text-stone-50",
    unknown: "border-dashed border-muted-foreground bg-transparent text-muted-foreground"
  }

  @doc "Shows the state of a ticket. Each state has its own color, and always its name."
  attr :finding, :map, required: true

  def state_badge(assigns) do
    assigns = assign(assigns, :color, Map.fetch!(@state_colors, assigns.finding.state))

    ~H"""
    <.badge
      data-state-badge
      variant="outline"
      class={"whitespace-nowrap border-transparent " <> @color}
    >
      {words(@finding.state)}
    </.badge>
    """
  end

  @wait_icons %{
    person: "lucide-user",
    agent: "lucide-bot",
    check: "lucide-circle-check",
    release: "lucide-tag",
    deploy: "lucide-rocket",
    issue: "lucide-circle-dot",
    external: "lucide-globe"
  }

  @doc "Shows what a ticket waits for: an icon, and its text below."
  attr :wait, :atom, required: true
  attr :detail, :string, default: nil

  def wait_label(assigns) do
    assigns = assign(assigns, :icon, @wait_icons[assigns.wait])

    ~H"""
    <div :if={@icon} data-wait={@wait} class="flex flex-col items-center gap-1 text-center text-xs">
      <.lucide name={@icon} class="size-5" />
      <span>{words(@wait)}</span>
      <span :if={@detail} class="text-muted-foreground">{@detail}</span>
    </div>
    """
  end

  @doc "Shows the work for a ticket that is on this computer and not merged."
  attr :work, :list, required: true

  def local_work(assigns) do
    {clean, open} = Enum.split_with(assigns.work, &(&1["commits"] + &1["changes"] == 0))
    assigns = assign(assigns, clean: length(clean), open: open)

    ~H"""
    <div class="space-y-1 text-xs whitespace-nowrap">
      <p
        :for={item <- @open}
        class="flex items-center gap-1.5"
        title={item["folder"] || item["branch"]}
      >
        <.lucide name={if item["folder"], do: "lucide-folder-git-2", else: "lucide-git-branch"} />
        <span :if={item["commits"] > 0}>{plural(item["commits"], "commit")}</span>
        <span :if={item["changes"] > 0} class="font-medium text-amber-700 dark:text-amber-400">
          {plural(item["changes"], "change")}
        </span>
      </p>
      <p :if={@clean > 0} class="text-muted-foreground">
        {plural(@clean, "worktree")}, nothing new
      </p>
    </div>
    """
  end

  @pull_states %{
    open: {"lucide-git-pull-request", "text-emerald-700 dark:text-emerald-400"},
    draft: {"lucide-git-pull-request-draft", "text-muted-foreground"},
    stuck: {"lucide-triangle-exclamation-point", "text-red-700 dark:text-red-400"},
    merged: {"lucide-git-merge", "text-violet-700 dark:text-violet-400"},
    not_found: {"lucide-git-pull-request-closed", "text-muted-foreground"}
  }

  @doc "Shows the state of a pull request: an icon, a color, and always its name."
  attr :state, :atom, required: true

  def pull_state(assigns) do
    {icon, color} = Map.fetch!(@pull_states, assigns.state)
    assigns = assign(assigns, icon: icon, color: color)

    ~H"""
    <span data-pull-state={@state} class={["inline-flex items-center gap-1 font-medium", @color]}>
      <.lucide name={@icon} /> {if @state == :not_found, do: "closed or older", else: @state}
    </span>
    """
  end

  @doc "The pull requests of a ticket in a table: each open one, and the number of merged ones."
  attr :pulls, :list, required: true
  attr :place, :map, default: nil
  attr :repository, :string, required: true

  def pulls(assigns) do
    {merged, other} =
      assigns.pulls
      |> Enum.reject(&(&1.state == :not_found))
      |> Enum.split_with(&(&1.state == :merged))

    {first, more} = Enum.split(other, 3)
    assigns = assign(assigns, first: first, more: length(more), merged: length(merged))

    ~H"""
    <div class="space-y-1 text-xs whitespace-nowrap">
      <div :for={pull <- @first} title={pull.title}>
        <p class="flex items-center gap-1.5">
          <a href={pull.url} class="underline-offset-4 hover:underline">
            {pull_name(pull, @repository)}
          </a>
          <.pull_state state={pull.state} />
        </p>
        <p :if={pull.reasons != []} class="text-muted-foreground">
          {Enum.join(pull.reasons, ", ")}
        </p>
      </div>
      <p :if={@more > 0} class="text-muted-foreground">and {@more} more</p>
      <p :if={@merged > 0} class="text-muted-foreground">
        {@merged} merged, {Koba.Flow.text(@place)}
      </p>
    </div>
    """
  end

  defp pull_name(pull, repository) do
    if String.downcase(pull.repository) == String.downcase(repository),
      do: "##{pull.number}",
      else: "#{pull.repository |> String.split("/") |> List.last()} ##{pull.number}"
  end

  @doc "Shows the step of a ticket, from 1 to 20."
  attr :step, :map, required: true

  def step(assigns) do
    ~H"""
    <div :if={@step} data-step={@step.number} class="w-28 space-y-1 text-xs" title={@step.reason}>
      <p class="font-medium tabular-nums">{@step.number}/20</p>
      <.progress
        value={@step.number * 5}
        class="h-1.5"
        aria-label={"Step #{@step.number} of 20: #{@step.name}"}
      />
      <p class="text-muted-foreground">{@step.name}</p>
    </div>
    """
  end

  @doc "The address of the tickets of some repositories. An empty list means all."
  def tickets_path([]), do: ~p"/tickets"
  def tickets_path(repositories), do: ~p"/tickets?#{[repos: Enum.join(repositories, ",")]}"

  @doc "The address of the planner for some repositories. An empty list means all."
  def plan_path([]), do: ~p"/plan"
  def plan_path(repositories), do: ~p"/plan?#{[repos: Enum.join(repositories, ",")]}"

  @doc "The number of a ticket as its tracker shows it: `#7`, or `APP-7`."
  def number(number) when is_integer(number), do: "##{number}"
  def number(number), do: number

  def project_names(projects), do: Enum.map_join(projects, ", ", & &1["name"])

  @doc "Says that the file of the workspace has an error."
  attr :error, :string, required: true

  def config_notice(assigns) do
    ~H"""
    <.alert :if={@error} id="config-error" variant="destructive">
      <.lucide name="lucide-circle-exclamation-point" />
      <.alert_title>koba.json has an error</.alert_title>
      <.alert_description>{@error}. Koba uses the last good file.</.alert_description>
    </.alert>
    """
  end

  def ticket_path(ticket), do: "/tickets/#{ticket.repository}/#{ticket.number}"

  @doc "A part of a DOM id for a repository."
  def slug(repository), do: String.replace(repository, ~r/[^\w-]/, "-")

  attr :repository, :string, required: true

  def repository_name(assigns) do
    ~H"""
    <.link
      navigate={tickets_path([@repository])}
      class="inline-flex items-center gap-1 text-xs text-muted-foreground hover:text-foreground"
    >
      <.lucide name="lucide-folder-git-2" class="size-3" /> {@repository}
    </.link>
    """
  end

  @doc "The tickets that wait for the owner, the oldest first."
  attr :tickets, :list, required: true
  attr :repository?, :boolean, default: true
  attr :work, :map, required: true

  def waiting_card(assigns) do
    ~H"""
    <.card id="waiting-for-you">
      <.card_header>
        <.card_title class="text-lg">Waiting for you ({length(@tickets)})</.card_title>
        <.card_description :if={@tickets == []}>No ticket waits for you.</.card_description>
      </.card_header>
      <.card_content :if={@tickets != []}>
        <ul class="divide-y">
          <li :for={ticket <- @tickets} class="space-y-1 py-4 first:pt-0 last:pb-0">
            <.repository_name :if={@repository?} repository={ticket.repository} />
            <div class="flex items-start justify-between gap-4">
              <.link
                navigate={ticket_path(ticket)}
                class="font-medium underline-offset-4 hover:underline"
              >
                {number(ticket.number)} {ticket.title}
              </.link>
              <.state_badge finding={ticket.finding} />
            </div>
            <KobaWeb.QuestionComponents.question_line asking={Koba.Work.of(@work.asking, ticket)} />
            <p class="text-sm">{ticket.finding.quote}</p>
            <p class="text-sm text-muted-foreground">
              Since {Calendar.strftime(ticket.finding.since, "%Y-%m-%d")}
              <span :if={step = Koba.Work.step(@work.active, ticket)}>
                · Step {step.number} of 20: {step.name}
              </span>
            </p>
            <KobaWeb.WorkComponents.work_button ticket={ticket} work={@work} />
          </li>
        </ul>
      </.card_content>
    </.card>
    """
  end

  @task_states %{
    "waiting" => {"waiting", "lucide-circle", "text-muted-foreground"},
    "running" =>
      {"running", "lucide-loader-circle motion-safe:animate-spin",
       "text-blue-600 dark:text-blue-400"},
    "done" => {"done", "lucide-circle-check", "text-emerald-700 dark:text-emerald-400"},
    "problem" =>
      {"found a problem", "lucide-triangle-exclamation-point",
       "text-amber-700 dark:text-amber-400"},
    "failed" => {"error", "lucide-circle-x", "text-red-700 dark:text-red-400"},
    "skipped" => {"skipped", "lucide-circle-minus", "text-muted-foreground"},
    "tried" => {"dry run", "lucide-flask-conical", "text-violet-700 dark:text-violet-400"},
    "stopped" => {"stopped", "lucide-circle-stop", "text-stone-700 dark:text-stone-300"},
    "interrupted" => {"interrupted", "lucide-unplug", "text-stone-700 dark:text-stone-300"}
  }

  @doc "Shows the state of a run or of a step: an icon with a color, and always its name."
  attr :state, :string, required: true
  attr :class, :string, default: nil

  def task_state(assigns) do
    {text, icon, color} = Map.fetch!(@task_states, assigns.state)
    assigns = assign(assigns, text: text, icon: icon, color: color)

    ~H"""
    <span
      data-task-state={@state}
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap text-sm font-medium",
        @color,
        @class
      ]}
    >
      <.lucide name={@icon} class="size-4 shrink-0" /> {@text}
    </span>
    """
  end

  @alerts %{
    "slower" => {"Slower", "lucide-timer"},
    "worse" => {"Worse", "lucide-trending-down"},
    "stuck" => {"Stuck", "lucide-hourglass"}
  }

  @doc "What waits to start, and the places of each kind of work. The page handles `unqueue`."
  attr :queue, :list, required: true
  attr :lanes, :map, default: nil

  def task_queue(assigns) do
    ~H"""
    <div :if={@queue != [] or busy?(@lanes)} id="queue" class="space-y-2 rounded-xl border p-4">
      <p :if={busy?(@lanes)} class="flex flex-wrap gap-x-6 gap-y-1 text-xs text-muted-foreground">
        <span :for={lane <- @lanes.lanes} data-lane={lane.lane}>
          <span class="font-medium text-foreground capitalize">{lane.lane}</span>
          {lane.busy} of {lane.places}<span :if={lane.waiting > 0}>, {lane.waiting} wait</span>
        </span>
        <span :if={@lanes.processor}>
          Processor {@lanes.processor}%, limit {@lanes.limit}%<span
            :if={@lanes.processor >= @lanes.limit}
            class="text-amber-700 dark:text-amber-400"
          >: new checks wait</span>
        </span>
      </p>
      <ul :if={@queue != []} class="space-y-1 text-sm">
        <li :for={job <- @queue} data-job={job.number} class="flex items-center gap-2">
          <.lucide name="lucide-hourglass" class="size-3.5 text-muted-foreground" />
          <span>{job.task["name"]}: {job.about}, waits</span>
          <button
            type="button"
            phx-click="unqueue"
            phx-value-number={job.number}
            class="text-xs font-medium underline-offset-4 hover:underline"
          >
            Remove
          </button>
        </li>
      </ul>
    </div>
    """
  end

  defp busy?(nil), do: false
  defp busy?(%{lanes: lanes}), do: Enum.any?(lanes, &(&1.busy + &1.waiting > 0))

  @doc "The open warnings about tasks. The page handles the event `dismiss`."
  attr :alerts, :list, required: true

  def task_alerts(assigns) do
    assigns = assign(assigns, kinds: @alerts)

    ~H"""
    <ul
      :if={@alerts != []}
      id="alerts"
      class="divide-y rounded-xl border border-amber-500/60 bg-amber-50 dark:bg-amber-950/30"
    >
      <li
        :for={alert <- @alerts}
        :key={alert.id}
        id={"alert-#{alert.id}"}
        data-alert={alert.kind}
        class="flex flex-wrap items-center justify-between gap-3 px-4 py-3 text-sm"
      >
        <div class="flex min-w-0 items-start gap-2">
          <.lucide
            name={elem(@kinds[alert.kind], 1)}
            class="mt-0.5 size-4 shrink-0 text-amber-700 dark:text-amber-400"
          />
          <p class="break-words">
            <span class="font-medium">{elem(@kinds[alert.kind], 0)}:</span> {alert.text}.
            <span class="text-muted-foreground">{local_time(alert.created_at)}</span>
          </p>
        </div>
        <div class="flex gap-2">
          <.link
            navigate={"/tasks/#{alert.task_id}?run=#{alert.run_id}"}
            class="self-center font-medium underline-offset-4 hover:underline"
          >
            See the run
          </.link>
          <SaladUI.Button.button
            size="sm"
            variant="outline"
            phx-click="dismiss"
            phx-value-id={alert.id}
            aria-label={"Close: " <> alert.text}
          >
            Close
          </SaladUI.Button.button>
        </div>
      </li>
    </ul>
    """
  end

  @doc "A time on the clock of this computer."
  def local_time(nil), do: "none"

  def local_time(time), do: Koba.Tasks.clock(time)

  def plural(count, word, many \\ nil)
  def plural(1, word, _many), do: "1 #{word}"
  def plural(count, word, many), do: "#{count} #{many || word <> "s"}"

  def read_time(nil), do: "none"
  def read_time(time), do: Calendar.strftime(time, "%Y-%m-%d %H:%M UTC")

  @doc "Changes a state name to text: `:waiting_answer` gives \"waiting answer\"."
  def words(nil), do: ""
  def words(name), do: name |> to_string() |> String.replace("_", " ")

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 300,
      transition: {"transition-all ease-out duration-300", "opacity-0", "opacity-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition: {"transition-all ease-in duration-200", "opacity-100", "opacity-0"}
    )
  end
end
