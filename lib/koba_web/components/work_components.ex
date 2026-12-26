defmodule KobaWeb.WorkComponents do
  @moduledoc "The button, the form, and the card of an agent. `KobaWeb.WorkHook` handles their events."
  use Phoenix.Component
  use SaladUI

  import KobaWeb.CoreComponents, only: [lucide: 1, number: 1, local_time: 1]

  alias Koba.Tickets.Progress
  alias Koba.Work

  @select "h-9 w-full rounded-md border border-input bg-background px-3 text-sm"

  @blue "text-blue-600 dark:text-blue-400"
  @amber "text-amber-700 dark:text-amber-400"
  @stone "text-stone-700 dark:text-stone-300"

  # What the state means for the owner. See decision 8 of `docs/specs/k21-questions.md`, and
  # decision 29 of `docs/specs/k23-steps-to-the-end.md`.
  @phases %{
    works:
      {"works", "lucide-loader-circle motion-safe:animate-spin", @blue,
       "The agent works. You have nothing to do."},
    decision:
      {"your decision", "lucide-circle-question-mark", @amber, "Your decision is needed."},
    test: {"your test", "lucide-flask-conical", @amber, "Do the test, and write the result."},
    message:
      {"finished its turn", "lucide-message-circle", @stone,
       "The agent stopped and asked you nothing. Nothing is necessary."},
    done:
      {"done", "lucide-circle-check", "text-emerald-700 dark:text-emerald-400",
       "The agent is done. Read its report."},
    failed:
      {"error", "lucide-circle-x", "text-red-700 dark:text-red-400",
       "The agent stopped with an error. Send a message to try again."},
    stopped:
      {"stopped", "lucide-circle-stop", @stone,
       "You stopped the agent. Send a message to continue."},
    interrupted:
      {"interrupted", "lucide-unplug", @stone,
       "Koba started again, so the program ended. Send a message to continue."},
    ended:
      {"ended", "lucide-circle-minus", "text-muted-foreground",
       "The session of the agent closed. Send a message to continue."}
  }

  attr :run, :map, required: true
  attr :asking, :map, default: nil, doc: "the open question of the ticket of this run"
  attr :sentence?, :boolean, default: false

  def work_state(assigns) do
    phase = Work.phase(assigns.run, questions(assigns.asking, assigns.run))
    {name, icon, color, sentence} = Map.fetch!(@phases, phase)

    assigns =
      assign(assigns, phase: phase, name: name, icon: icon, color: color, sentence: sentence)

    ~H"""
    <span
      data-work-state={@run.state}
      data-phase={@phase}
      class={["inline-flex items-center gap-1.5 text-sm font-medium", @color]}
    >
      <.lucide name={@icon} class="size-4 shrink-0" />
      <span class="whitespace-nowrap">{@name}</span>
    </span>
    <span :if={@sentence?} class="text-sm">{@sentence}</span>
    """
  end

  # A ticket can have an earlier agent, and the question is not from that one.
  defp questions(%{run: %{id: id}, questions: questions}, %{id: id}), do: questions
  defp questions(_, _), do: []

  @doc "Starts an agent for the ticket, or shows the one that works on it."
  attr :ticket, :map, required: true
  attr :work, :map, required: true

  def work_button(assigns) do
    assigns =
      assign(assigns,
        run: Work.of(assigns.work.active, assigns.ticket),
        asking: Work.of(assigns.work.asking, assigns.ticket)
      )

    ~H"""
    <.link
      :if={@run}
      navigate={"/tickets/#{@ticket.repository}/#{@ticket.number}"}
      class="block space-y-0.5 text-xs text-muted-foreground"
    >
      <.work_state run={@run} asking={@asking} />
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
            {@start.ticket.title}. Koba does all 20 steps by itself, in the worktree of this ticket. It
            pushes and releases only with complete evidence, and asks you only when the ticket does
            not answer something.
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
                  Koba runs each step on this computer, and you see it on this page.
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
                  A new session with one tab for each step, also from another computer.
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

          <.no_checks :if={@start.unchecked?} id="start-no-checks" />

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

  @doc "Says early that Koba must ask, and not after an hour of work."
  attr :id, :string, required: true

  def no_checks(assigns) do
    ~H"""
    <.alert id={@id}>
      <.lucide name="lucide-triangle-exclamation-point" />
      <.alert_title>This repository has no checks</.alert_title>
      <.alert_description>
        Koba has no evidence that the change works, so it stops at step 12 and asks you before the push.
        To prevent this, add a task <code>checks</code>
        to <code>mise.toml</code>, or name a program in <code>.koba/steps/09.md</code>.
      </.alert_description>
    </.alert>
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

  @doc "The steps, for a list of the form."
  attr :value, :string, default: nil

  def step_options(assigns) do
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

  @doc "What an agent does, and how to help it. A decision has its own callout above this."
  attr :run, :map, required: true
  attr :work, :map, required: true
  attr :asking, :map, default: nil

  def work_run(assigns) do
    run = assigns.run
    questions = questions(assigns.asking, run)

    assigns =
      assign(assigns,
        phase: Work.phase(run, questions),
        open?: questions != [],
        answers: Work.Questions.answers(run)
      )

    ~H"""
    <div id={"run-" <> @run.id} class="space-y-4">
      <%!-- The callout above already says that a decision is necessary. --%>
      <div
        :if={@phase != :decision}
        id="agent-state"
        role="status"
        tabindex="-1"
        class="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-md outline-offset-4"
      >
        <.work_state run={@run} asking={@asking} sentence?={true} />
      </div>

      <ul :if={@answers != []} id="last-answers" class="space-y-1 text-sm">
        <li
          :for={question <- @answers}
          data-closed-by={question.closed_by}
          class="flex items-start gap-1.5 wrap-anywhere"
        >
          <.lucide
            name={if question.state == "answered", do: "lucide-check", else: "lucide-minus"}
            class="mt-0.5 shrink-0"
          />
          <span class="line-clamp-3 min-w-0">
            {question.parts["question"]} <span class="font-medium">{closed(question)}</span>,
            <span class="text-muted-foreground">{time(question.closed_at)}</span>
          </span>
        </li>
      </ul>

      <p :if={@run.step} class="flex flex-wrap gap-x-4 gap-y-1 text-sm">
        <span data-agent-step={@run.step} class="font-medium">
          Step {@run.step} of 20: {step_name(@run.step)}
        </span>
        <span :if={@run.step_text} class="text-muted-foreground">{@run.step_text}</span>
      </p>

      <p class="text-sm wrap-anywhere text-muted-foreground">
        <span :if={@run.place == "headless"}>Headless on this computer</span>
        <span :if={@run.place == "rex"}>
          Rex session <code>{Work.label(@run)}</code> on {@run.server || "this computer"}
        </span>
        · <code>{@run.folder}</code>
        · started {local_time(@run.started_at)}
        <span :if={@run.cost > 0}>· ${:erlang.float_to_binary(@run.cost, decimals: 2)} at API prices</span>
      </p>

      <.agent_message
        :if={@run.message && @run.state != "asks"}
        run={@run}
        phase={@phase}
        open?={@open?}
      />
      <.terminal :if={@run.state != "asks"} run={@run} work={@work} />

      <details
        :if={@open? and @work.allowed?}
        id={"actions-" <> @run.id}
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes("open")}
      >
        <summary class="cursor-pointer text-sm">More actions</summary>
        <div class="mt-3 space-y-4"><.actions run={@run} work={@work} /></div>
      </details>
      <.actions :if={!@open? and @work.allowed?} run={@run} work={@work} />

      <details id={"events-" <> @run.id} phx-mounted={Phoenix.LiveView.JS.ignore_attributes("open")}>
        <summary class="cursor-pointer text-sm">What the agent did</summary>
        <div class="mt-2"><.agent_events run={@run} conversation={@run.id} /></div>
      </details>
    </div>
    """
  end

  @doc "The last events of an agent, and how to continue its conversation in a terminal."
  attr :run, :map, required: true
  attr :conversation, :string, default: nil
  attr :last, :integer, default: 12

  def agent_events(assigns) do
    events = assigns.run.events |> Enum.reverse() |> Enum.take(assigns.last)
    assigns = assign(assigns, :events, events)

    ~H"""
    <ol class="space-y-1 text-xs">
      <li :for={event <- @events} class="flex gap-3">
        <time class="shrink-0 text-muted-foreground tabular-nums">{clock(event["at"])}</time>
        <span class="shrink-0 font-medium">{event_name(event)}</span>
        <span class="line-clamp-2 min-w-0 wrap-anywhere text-muted-foreground">{event["text"]}</span>
      </li>
    </ol>
    <p :if={@conversation} class="mt-3 text-xs wrap-anywhere text-muted-foreground">
      To continue in a terminal, stop the agent, and then run in its worktree:
      <code>claude --resume {@conversation}</code>
    </p>
    """
  end

  defp closed(%{state: "answered", answer: answer}), do: answer
  defp closed(%{closed_by: "message", answer: text}), do: "You wrote: #{text}"
  defp closed(%{closed_by: "terminal", answer: text}), do: "In the terminal: #{text}"
  defp closed(%{closed_by: "stop"}), do: "Closed, because you stopped the agent"
  defp closed(_question), do: "Closed without an answer"

  defp time(at), do: at |> local_time() |> String.slice(-5, 5)

  @doc "The last words of the agent: an error, a test, a report, or a message."
  attr :run, :map, required: true
  attr :phase, :atom, required: true
  attr :open?, :boolean, required: true

  def agent_message(%{run: %{state: "failed"}} = assigns) do
    ~H"""
    <.alert id="agent-error" variant="destructive">
      <.lucide name="lucide-circle-x" />
      <.alert_title>Error of the agent</.alert_title>
      <.alert_description data-agent-message class="max-h-96 overflow-y-auto">
        <.agent_text text={@run.message} />
      </.alert_description>
    </.alert>
    """
  end

  def agent_message(%{open?: true} = assigns) do
    ~H"""
    <details id="agent-message" phx-mounted={Phoenix.LiveView.JS.ignore_attributes("open")}>
      <summary class="cursor-pointer text-sm">Message of the agent</summary>
      <div data-agent-message class="mt-2 max-h-96 overflow-y-auto rounded-xl border p-4">
        <.agent_text text={@run.message} />
      </div>
    </details>
    """
  end

  def agent_message(assigns) do
    ~H"""
    <section aria-labelledby="agent-message-title" class="space-y-2">
      <h4 id="agent-message-title" class="text-sm font-semibold">
        {case @phase do
          :test -> "Test for you"
          :done -> "Report of the agent"
          _ -> "Message of the agent"
        end}
      </h4>
      <div data-agent-message class="max-h-96 overflow-y-auto rounded-xl border p-4">
        <.agent_text text={@run.message} />
      </div>
    </section>
    """
  end

  @doc "The terminal of an agent on Rex, with the keys that a question needs."
  attr :run, :map, required: true
  attr :work, :map, required: true

  def terminal(assigns) do
    run = assigns.run

    assigns =
      assign(assigns,
        screen: run.finished_at == nil && assigns.work.screens[run.id],
        terminal?: run.place == "rex" and run.session != nil and run.finished_at == nil
      )

    ~H"""
    <pre
      :if={@screen}
      data-screen
      class="max-h-96 overflow-auto rounded-xl border bg-muted p-4 text-xs"
    ><code>{@screen}</code></pre>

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
      <%!-- The session of a step takes no keys. --%>
      <span
        :if={@screen && @run.mode == "single"}
        class="flex flex-wrap items-center gap-1 text-xs"
      >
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
    """
  end

  attr :run, :map, required: true
  attr :work, :map, required: true

  defp actions(assigns) do
    run = assigns.run

    assigns =
      assign(assigns,
        select: @select,
        new?: not Work.talked?(run),
        next: min((run.step || 0) + 1, 20),
        writes?:
          run.state not in ["starting", "asks"] and
            not (run.state == "working" and run.place == "headless")
      )

    ~H"""
    <form :if={@writes?} id={"say-" <> @run.id} phx-submit="work-say" class="space-y-3">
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

    <div class="flex flex-wrap items-center gap-2">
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
        class="h-auto min-h-9 whitespace-normal"
        phx-click="work-push"
        phx-value-id={@run.id}
        phx-value-allow={to_string(!@run.may_push)}
      >
        {if @run.may_push,
          do: "May push: yes. Take it back",
          else: "May push: no. Permit it from the next message"}
      </.button>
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
  defp event_name(%{"event" => "ask"}), do: "Question"
  defp event_name(%{"event" => "PermissionRequest", "tool" => tool}), do: "Asks for #{tool}"
  defp event_name(%{"event" => "note"}), do: "Note"
  defp event_name(%{"event" => "failed"}), do: "Error"
  defp event_name(%{"event" => "say"}), do: "Claude"
  defp event_name(%{"event" => "retry"}), do: "No answer"
  defp event_name(%{"event" => "result", "error" => _}), do: "Error"
  defp event_name(%{"event" => "result"}), do: "Result"
  defp event_name(%{"event" => "refused", "tool" => "StructuredOutput"}), do: "Wrong result"
  defp event_name(%{"tool" => tool}), do: tool
  defp event_name(%{"event" => event}), do: event
end
