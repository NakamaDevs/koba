defmodule KobaWeb.WorkComponents do
  @moduledoc "The button, the form, and the card of an agent. `KobaWeb.WorkHook` handles their events."
  use Phoenix.Component
  use SaladUI

  import KobaWeb.CoreComponents, only: [lucide: 1, number: 1, local_time: 1]

  alias Koba.Tickets.Progress
  alias Koba.Work

  @select "h-9 w-full rounded-md border border-input bg-background px-3 text-sm"

  @states %{
    "starting" =>
      {"starting", "lucide-loader-circle motion-safe:animate-spin",
       "text-blue-600 dark:text-blue-400"},
    "working" =>
      {"working", "lucide-loader-circle motion-safe:animate-spin",
       "text-blue-600 dark:text-blue-400"},
    "asks" => {"asks you", "lucide-circle-question-mark", "text-amber-700 dark:text-amber-400"},
    "waits" => {"your turn", "lucide-message-circle", "text-amber-700 dark:text-amber-400"},
    "ended" => {"ended", "lucide-circle-check", "text-muted-foreground"},
    "stopped" => {"stopped", "lucide-circle-stop", "text-stone-700 dark:text-stone-300"},
    "interrupted" => {"interrupted", "lucide-unplug", "text-stone-700 dark:text-stone-300"},
    "failed" => {"error", "lucide-circle-x", "text-red-700 dark:text-red-400"}
  }

  attr :run, :map, required: true

  def work_state(assigns) do
    {text, icon, color} = Map.fetch!(@states, assigns.run.state)
    assigns = assign(assigns, text: text, icon: icon, color: color)

    ~H"""
    <span
      data-work-state={@run.state}
      class={["inline-flex items-center gap-1.5 whitespace-nowrap text-sm font-medium", @color]}
    >
      <.lucide name={@icon} class="size-4 shrink-0" /> {@text}
    </span>
    """
  end

  @doc "Starts an agent for the ticket, or shows the one that works on it."
  attr :ticket, :map, required: true
  attr :work, :map, required: true

  def work_button(assigns) do
    assigns = assign(assigns, :run, Work.of(assigns.work.active, assigns.ticket))

    ~H"""
    <.link
      :if={@run}
      navigate={"/tickets/#{@ticket.repository}/#{@ticket.number}"}
      class="block space-y-0.5 text-xs text-muted-foreground"
    >
      <.work_state run={@run} />
      <span :if={@run.step} class="block whitespace-nowrap">Step {@run.step} of 20</span>
    </.link>
    <.button
      :if={!@run and @work.allowed?}
      variant="outline"
      size="sm"
      phx-click="work-open"
      phx-value-repository={@ticket.repository}
      phx-value-number={@ticket.number}
      aria-label={"Start work on #{number(@ticket.number)}"}
    >
      <.lucide name="lucide-bot" class="mr-2" /> Start
    </.button>
    """
  end

  @doc "The form that starts an agent."
  attr :work, :map, required: true

  def work_dialog(assigns) do
    assigns = assign(assigns, select: @select, start: assigns.work.start)

    ~H"""
    <.dialog :if={@start} id="start-work" open={true} on-close="work-close">
      <.dialog_content class="max-h-[90vh] overflow-y-auto">
        <.dialog_header>
          <.dialog_title>Start work on {number(@start.ticket.number)}</.dialog_title>
          <.dialog_description>
            {@start.ticket.title}. The agent works in the worktree of this ticket.
          </.dialog_description>
        </.dialog_header>
        <form id="start-work-form" phx-change="work-change" phx-submit="work-start" class="space-y-4">
          <fieldset class="space-y-2">
            <legend class="text-sm font-medium">Where</legend>
            <label class="flex items-start gap-2 text-sm">
              <input
                type="radio"
                name="start[place]"
                value="headless"
                checked={@start.form["place"] == "headless"}
                class="mt-1"
              />
              <span>
                Headless
                <span class="block text-xs text-muted-foreground">
                  Koba runs the agent on this computer, and you answer on this page.
                </span>
              </span>
            </label>
            <label class="flex items-start gap-2 text-sm">
              <input
                type="radio"
                name="start[place]"
                value="rex"
                checked={@start.form["place"] == "rex"}
                class="mt-1"
              />
              <span>
                Rex
                <span class="block text-xs text-muted-foreground">
                  A new session that you can open in Rex, also from another computer.
                </span>
              </span>
            </label>
          </fieldset>

          <label :if={@start.form["place"] == "rex"} class="block space-y-1 text-sm">
            <span class="font-medium">Rex server</span>
            <select name="start[server]" class={@select}>
              <.server_options servers={@work.servers} value={@start.form["server"]} />
            </select>
            <span :if={!@work.servers} class="text-xs text-muted-foreground">
              Koba looks for the servers…
            </span>
          </label>

          <div class="grid gap-4 sm:grid-cols-2">
            <label class="block space-y-1 text-sm">
              <span class="font-medium">Start at step</span>
              <select name="start[step]" class={@select}>
                <.step_options value={@start.form["step"]} />
              </select>
            </label>
            <label :if={@start.ticket.work == []} class="block space-y-1 text-sm">
              <span class="font-medium">Kind of change</span>
              <select name="start[kind]" class={@select}>
                {Phoenix.HTML.Form.options_for_select(Work.kinds(), @start.form["kind"])}
              </select>
            </label>
          </div>

          <label class="block space-y-1 text-sm">
            <span class="font-medium">Message for the agent (optional)</span>
            <.textarea name="start[text]" value={@start.form["text"]} rows="3" />
          </label>

          <label class="flex items-start gap-2 text-sm">
            <input type="hidden" name="start[may_push]" value="false" />
            <input
              type="checkbox"
              name="start[may_push]"
              value="true"
              checked={@start.form["may_push"] == "true"}
              class="mt-1"
            />
            <span>
              May push and open a pull request
              <span class="block text-xs text-muted-foreground">
                A merge, a release, and a deployment always need you.
              </span>
            </span>
          </label>

          <p :if={@start.error} role="alert" class="text-sm text-red-700 dark:text-red-400">
            {@start.error}
          </p>
          <.dialog_footer>
            <.button type="submit" phx-disable-with="Starting…">
              <.lucide name="lucide-bot" class="mr-2" /> Start the agent
            </.button>
          </.dialog_footer>
        </form>
      </.dialog_content>
    </.dialog>
    """
  end

  attr :servers, :list, required: true
  attr :value, :string, required: true

  def server_options(assigns) do
    ~H"""
    <option value="" selected={@value in [nil, ""]}>This computer</option>
    <option
      :for={server <- named(@servers, @value)}
      value={server.label}
      selected={server.label == @value}
      disabled={!server.reachable?}
    >
      {server.label}{if !server.reachable?, do: " (no answer)"}
    </option>
    """
  end

  # The default is in the list also before Koba has the answer of `rex hosts`.
  defp named(nil, value) when value in [nil, ""], do: []
  defp named(nil, value), do: [%{label: value, reachable?: true}]
  defp named(servers, _value), do: Enum.filter(servers, & &1.label)

  attr :value, :string, default: nil

  defp step_options(assigns) do
    ~H"""
    <option
      :for={{number, name} <- Progress.steps()}
      value={number}
      selected={to_string(number) == @value}
    >
      {number}. {name}
    </option>
    """
  end

  @doc "What an agent does, and how to help it."
  attr :run, :map, required: true
  attr :work, :map, required: true

  def work_run(assigns) do
    run = assigns.run

    assigns =
      assign(assigns,
        select: @select,
        screen: run.finished_at == nil && assigns.work.screens[run.id],
        new?: not Work.talked?(run),
        next: min((run.step || 0) + 1, 20),
        events: run.events |> Enum.reverse() |> Enum.take(12),
        terminal?: run.place == "rex" and run.session != nil and run.finished_at == nil,
        writes?:
          run.state not in ["starting", "asks"] and
            not (run.state == "working" and run.place == "headless")
      )

    ~H"""
    <div id={"run-" <> @run.id} class="space-y-4">
      <div class="flex flex-wrap items-center gap-x-4 gap-y-1">
        <.work_state run={@run} />
        <span :if={@run.step} data-agent-step={@run.step} class="text-sm font-medium">
          Step {@run.step} of 20: {step_name(@run.step)}
        </span>
        <span :if={@run.step_text} class="text-sm text-muted-foreground">{@run.step_text}</span>
      </div>

      <p class="text-sm text-muted-foreground">
        <span :if={@run.place == "headless"}>Headless on this computer</span>
        <span :if={@run.place == "rex"}>
          Rex session <code>{Work.label(@run)}</code> on {@run.server || "this computer"}
        </span>
        · <code>{@run.folder}</code>
        · started {local_time(@run.started_at)}
        <span :if={@run.cost > 0}>· ${:erlang.float_to_binary(@run.cost, decimals: 2)} at API prices</span>
      </p>

      <div
        :if={@run.message}
        data-agent-message
        class="max-h-96 overflow-y-auto rounded-xl border p-4"
      >
        <.agent_text text={@run.message} />
      </div>

      <div :if={@screen} class="space-y-2">
        <pre data-screen class="max-h-96 overflow-auto rounded-xl border bg-muted p-4 text-xs"><code>{@screen}</code></pre>
      </div>

      <div :if={@terminal? and @work.allowed?} class="flex flex-wrap items-center gap-2">
        <.button variant="outline" size="sm" phx-click="work-screen" phx-value-id={@run.id}>
          <.lucide name="lucide-terminal" class="mr-2" />
          {if @screen, do: "Read the terminal again", else: "Show the terminal"}
        </.button>
        <.button :if={@screen} variant="ghost" size="sm" phx-click="work-hide" phx-value-id={@run.id}>
          Hide
        </.button>
        <.button variant="outline" size="sm" phx-click="work-show" phx-value-id={@run.id}>
          <.lucide name="lucide-app-window" class="mr-2" /> Open in the Rex app
        </.button>
        <span :if={@screen} class="flex flex-wrap items-center gap-1 text-xs">
          Send a key:
          <.button
            :for={key <- ~w(1 2 3 4 up down enter escape)}
            variant="outline"
            size="sm"
            phx-click="work-key"
            phx-value-id={@run.id}
            phx-value-key={key}
          >
            {key}
          </.button>
        </span>
      </div>

      <div :if={@run.state == "asks" and Work.trust?(@screen)} class="space-y-2 text-sm">
        <p>
          Claude Code asks this one time for each repository. Say yes only if you trust its files,
          because they can run code.
        </p>
        <.button :if={@work.allowed?} size="sm" phx-click="work-trust" phx-value-id={@run.id}>
          Yes, I trust this repository
        </.button>
      </div>
      <p :if={@run.state == "asks" and not Work.trust?(@screen)} class="text-sm">
        The question is in the terminal. Show it, and answer with a key.
      </p>

      <form
        :if={@writes? and @work.allowed?}
        id={"say-" <> @run.id}
        phx-submit="work-say"
        class="space-y-3"
      >
        <input type="hidden" name="run" value={@run.id} />
        <label class="block space-y-1 text-sm">
          <span class="font-medium">Your message</span>
          <.textarea id={"text-" <> @run.id} name="text" value="" rows="3" />
        </label>
        <div class="flex flex-wrap items-end gap-3">
          <label class="block w-72 max-w-full space-y-1 text-sm">
            <span class="font-medium">Go to step</span>
            <select name="step" class={@select}>
              <option value="">Stay at this step</option>
              <.step_options />
            </select>
          </label>
          <.button type="submit" size="sm" phx-disable-with="Sending…">Send</.button>
          <.button
            type="button"
            variant="outline"
            size="sm"
            phx-click="work-say"
            phx-value-run={@run.id}
            phx-value-step={!@new? && @next}
          >
            {if @new?, do: "Start again", else: "Next: #{@next}. #{step_name(@next)}"}
          </.button>
        </div>
      </form>

      <div :if={@work.allowed?} class="flex flex-wrap items-center gap-2">
        <.button
          :if={!@run.finished_at}
          variant="outline"
          size="sm"
          phx-click="work-stop"
          phx-value-id={@run.id}
        >
          <.lucide name="lucide-circle-stop" class="mr-2" /> Stop the agent
        </.button>
        <.button
          :if={@run.place == "headless"}
          variant="ghost"
          size="sm"
          phx-click="work-push"
          phx-value-id={@run.id}
          phx-value-allow={to_string(!@run.may_push)}
        >
          {if @run.may_push,
            do: "May push: yes. Take it back",
            else: "May push: no. Permit it from the next message"}
        </.button>
      </div>

      <details id={"events-" <> @run.id} phx-mounted={Phoenix.LiveView.JS.ignore_attributes("open")}>
        <summary class="cursor-pointer text-sm">What the agent did</summary>
        <ol class="mt-2 space-y-1 text-xs">
          <li :for={event <- @events} class="flex gap-3">
            <time class="shrink-0 text-muted-foreground tabular-nums">{clock(event["at"])}</time>
            <span class="shrink-0 font-medium">{event_name(event)}</span>
            <span class="min-w-0 truncate text-muted-foreground">{event["text"]}</span>
          </li>
        </ol>
        <p class="mt-3 text-xs text-muted-foreground">
          To continue in a terminal, stop the agent, and then run in its worktree:
          <code>claude --resume {@run.id}</code>
        </p>
      </details>
    </div>
    """
  end

  @doc "The text of an agent, with its Markdown."
  attr :text, :string, required: true

  def agent_text(assigns) do
    ~H"""
    <div class="agent-text text-sm">{KobaWeb.Markdown.html(@text)}</div>
    """
  end

  def step_name(number), do: Progress.steps() |> List.keyfind(number, 0) |> elem(1)

  defp clock(seconds) when is_integer(seconds),
    do: seconds |> DateTime.from_unix!() |> local_time() |> String.slice(-5, 5)

  defp clock(_), do: ""

  defp event_name(%{"event" => "step", "step" => step}), do: "Step #{step}"
  defp event_name(%{"event" => "UserPromptSubmit"}), do: "Message"
  defp event_name(%{"event" => "Stop"}), do: "Answer"
  defp event_name(%{"event" => "PermissionRequest", "tool" => tool}), do: "Asks for #{tool}"
  defp event_name(%{"event" => "note"}), do: "Note"
  defp event_name(%{"event" => "failed"}), do: "Error"
  defp event_name(%{"tool" => tool}), do: tool
  defp event_name(%{"event" => event}), do: event
end
