defmodule KobaWeb.StoryComponents do
  @moduledoc """
  The card of a run with steps: what works now, and what each step did and decided. `KobaWeb.WorkHook`
  handles the events. See `docs/specs/k23-steps-to-the-end.md`.
  """
  use Phoenix.Component
  use SaladUI

  import KobaWeb.CoreComponents, only: [lucide: 1, local_time: 1]

  import KobaWeb.WorkComponents,
    only: [
      work_state: 1,
      agent_message: 1,
      no_checks: 1,
      agent_events: 1,
      terminal: 1,
      step_options: 1,
      step_name: 1
    ]

  alias Koba.Work
  alias Koba.Work.Runner
  alias Phoenix.LiveView.JS

  @blue "text-blue-600 dark:text-blue-400"
  @amber "text-amber-700 dark:text-amber-400"
  @green "text-emerald-700 dark:text-emerald-400"
  @red "text-red-700 dark:text-red-400"
  @grey "text-muted-foreground"

  # The words, the icon, and the color of a step. The words also say it without the color.
  @states %{
    "starting" => {"starts", "lucide-loader-circle motion-safe:animate-spin", @blue},
    "working" => {"works now", "lucide-loader-circle motion-safe:animate-spin", @blue},
    "waits" => {"waits for another person", "lucide-clock", @amber},
    "done" => {"done", "lucide-circle-check", @green},
    "answered" => {"you answered", "lucide-circle-check", @green},
    "nothing_to_do" => {"nothing to do", "lucide-circle-check", @green},
    "changes_needed" => {"found defects", "lucide-circle-x", @amber},
    "returned" => {"sent back", "lucide-circle-x", @amber},
    "base" => {"needs the newest main branch", "lucide-circle-x", @amber},
    "handed_over" => {"given to Claude", "lucide-bot", @grey},
    "failed" => {"error", "lucide-circle-x", @red},
    "stopped" => {"stopped", "lucide-circle-stop", @grey},
    "not_needed" => {"not needed", "lucide-circle-minus", @grey}
  }

  @conditions %{
    "criteria" => "Each criterion has evidence",
    "checks" => "All checks passed on this commit",
    "clean" => "All changes are in the commit",
    "review" => "The review has no open finding",
    "scope" => "All files are in the plan",
    "data" => "No data is lost without a way back"
  }

  @doc "What Koba does with the ticket, and how to help it. A question has its own callout above this."
  attr :run, :map, required: true
  attr :story, :map, required: true
  attr :work, :map, required: true
  attr :asking, :map, default: nil

  def story_run(assigns) do
    %{run: run, story: story} = assigns
    questions = if run.state in ~w(starting working), do: [], else: story.questions

    assigns =
      assign(assigns,
        phase: Work.phase(run, questions),
        until: run.state in ~w(starting working) && story.questions != [] && story.needed_step,
        shown: Enum.reject(story.steps, &(&1.state in ~w(before later))),
        before: Enum.filter(story.steps, &(&1.state == "before")),
        later: Enum.filter(story.steps, &(&1.state == "later"))
      )

    ~H"""
    <div id={"run-" <> @run.id} class="space-y-5">
      <div
        :if={@phase != :decision}
        id="agent-state"
        role="status"
        tabindex="-1"
        class="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-md outline-offset-4"
      >
        <.work_state run={@run} asking={@asking} />
        <span class="text-sm">{sentence(@phase, @until)}</span>
      </div>

      <.alert :if={@story.current && Runner.unanswered?(@story.current)} id="rex-silent">
        <.lucide name="lucide-unplug" />
        <.alert_title>Rex does not answer</.alert_title>
        <.alert_description>
          Koba does not know what step {@run.step} does now. It asks Rex again by itself, and goes on when
          Rex is back. If this stays, look at the Rex server on {@run.server || "this computer"}.
        </.alert_description>
      </.alert>

      <.no_checks :if={@run.unchecked && @phase != :done && (@run.step || 1) < 12} id="no-checks" />

      <section
        :if={@run.step && @phase != :done}
        id="current-step"
        aria-label="Current step"
        class="space-y-2 rounded-xl border bg-muted/40 p-4"
      >
        <h3 data-agent-step={@run.step} class="text-xl font-semibold tracking-tight">
          Step {@run.step} of 20: {step_name(@run.step)}
        </h3>
        <p :if={@story.current} class="text-sm text-muted-foreground">
          {who(@story.current, @run)}
        </p>
        <p :if={@phase == :decision && @story.needed_step} class="text-sm text-muted-foreground">
          Koba waits for your answer before step {@story.needed_step}.
        </p>
        <.progress value={@run.step * 5} class="h-2" aria-label="Steps" />
        <div
          :if={@run.state == "working" && @run.events != [] && session?(@story.current)}
          id="live-events"
          class="pt-1"
        >
          <.agent_events run={@run} last={3} />
        </div>
      </section>

      <.agent_message
        :if={@run.message && @run.state != "asks" && @phase != :decision}
        run={@run}
        phase={@phase}
        open?={false}
      />

      <.button
        :if={@phase in [:failed, :stopped, :ended, :interrupted] and @work.allowed?}
        id="go-on"
        phx-click="work-say"
        phx-value-run={@run.id}
      >
        <.lucide name="lucide-arrow-right" class="mr-2" /> Go on
      </.button>

      <section :if={@shown != []} aria-labelledby="run-steps-title" class="space-y-3">
        <h3 id="run-steps-title" class="text-sm font-semibold">What each step did and decided</h3>
        <ol id="run-steps" class="space-y-4">
          <.step :for={step <- @shown} :key={step.number} step={step} current={@run.step} />
        </ol>
        <p :if={@later != []} id="later-steps" class="text-sm text-muted-foreground">
          <span class="font-medium">Later:</span> {names(@later)}
        </p>
        <p :if={@before != []} id="earlier-steps" class="text-sm text-muted-foreground">
          <span class="font-medium">Not in this run:</span> {names(@before)}
        </p>
      </section>

      <.terminal :if={@run.state != "asks" and @run.block != nil} run={@run} work={@work} />

      <details
        :if={@work.allowed?}
        id={"actions-" <> @run.id}
        phx-mounted={JS.ignore_attributes("open")}
      >
        <summary class="cursor-pointer text-sm">Write to Koba, or start a step again</summary>
        <form id={"say-" <> @run.id} phx-submit="work-say" class="mt-3 space-y-3">
          <input type="hidden" name="run" value={@run.id} />
          <label class="block space-y-1 text-sm">
            <span class="font-medium">Your message</span>
            <.textarea id={"text-" <> @run.id} name="text" value="" rows="3" />
          </label>
          <label class="block w-72 max-w-full space-y-1 text-sm">
            <span class="font-medium">Start this step again</span>
            <select
              name="step"
              aria-describedby={"again-" <> @run.id}
              class="h-9 w-full rounded-md border border-input bg-background px-3 text-sm"
            >
              <option value="">No, only send the message</option>
              <.step_options />
            </select>
          </label>
          <p id={"again-" <> @run.id} class="text-xs text-muted-foreground">
            Koba then does this step and all later steps again, without their earlier results.
          </p>
          <.button type="submit" size="sm" phx-disable-with="Sending…">Send</.button>
        </form>
      </details>

      <details id={"events-" <> @run.id} phx-mounted={JS.ignore_attributes("open")}>
        <summary class="cursor-pointer text-sm">Details of this run</summary>
        <div class="mt-3 space-y-3">
          <p class="text-sm wrap-anywhere text-muted-foreground">
            <span :if={@run.place == "headless"}>Headless on this computer</span>
            <span :if={@run.place == "rex"}>
              Rex session <code>{Work.label(@run)}</code> on {@run.server || "this computer"}
            </span>
            · <code>{@run.folder}</code>
            · started {local_time(@run.started_at)}
            <span :if={@run.cost > 0}>
              · ${:erlang.float_to_binary(@run.cost, decimals: 2)} at API prices
            </span>
          </p>
          <.agent_events
            run={@run}
            conversation={
              @story.current && @story.current.kind in ~w(claude fix) && @story.current.id
            }
          />
        </div>
      </details>

      <.button
        :if={!@run.finished_at and @work.allowed?}
        variant="outline"
        size="sm"
        phx-click="work-stop"
        phx-value-id={@run.id}
      >
        <.lucide name="lucide-circle-stop" class="mr-2" />
        {if @phase == :done, do: "Close this agent", else: "Stop the agent"}
      </.button>
    </div>
    """
  end

  defp session?(attempt), do: attempt != nil and attempt.kind in ~w(claude fix)

  defp sentence(:works, step) when is_integer(step),
    do: "Koba goes on without your answer until step #{step}."

  defp sentence(:works, _), do: "You have nothing to do."
  defp sentence(:done, _), do: "All steps are done. You have nothing to do."
  defp sentence(:failed, _), do: "A step has an error. Go on to try it again."
  defp sentence(:stopped, _), do: "You stopped the agent. Its worktree is still there."
  defp sentence(_, _), do: "The agent stopped. Go on to continue."

  defp who(attempt, run) do
    since = "since #{clock(attempt.started_at)}"

    case attempt do
      %{state: "waits", kind: "owner"} ->
        "Only you can do this step."

      %{state: "waits"} ->
        "Koba waits for another person, and looks again by itself."

      %{kind: "program"} ->
        "A program does this step, #{since}."

      %{kind: "fix"} ->
        "The program of this step failed. Claude corrects the cause, #{since}."

      _ when run.state == "asks" ->
        "The terminal has a question before Claude can start."

      _ ->
        "Claude does this step, #{since}."
    end
  end

  attr :step, :map, required: true
  attr :current, :integer, required: true

  defp step(assigns) do
    step = assigns.step
    {name, icon, color} = state(step)
    {first, more} = Enum.split(step.decisions, 3)

    assigns =
      assign(assigns,
        id: "run-step-#{step.number}",
        name: name,
        icon: icon,
        color: color,
        first: first,
        more: more,
        handoff: (step.attempt && step.attempt.handoff) || %{},
        proof: proof(step.attempt)
      )

    ~H"""
    <li
      id={@id}
      data-step-state={@step.state}
      aria-current={@step.number == @current && "step"}
      class="flex gap-3"
    >
      <.lucide name={@icon} class={"mt-0.5 size-5 shrink-0 #{@color}"} />
      <div class="min-w-0 flex-1 space-y-1.5 text-sm">
        <p class="flex flex-wrap items-baseline gap-x-2">
          <span class={["font-medium", @step.state == "not_needed" && "text-muted-foreground"]}>
            {@step.number}. {@step.name}
          </span>
          <span class={["text-xs font-medium", @color]}>{@name}</span>
        </p>
        <p :if={@step.summary} data-summary class="line-clamp-3 wrap-anywhere">
          {KobaWeb.Markdown.plain(@step.summary)}
        </p>
        <div :if={@step.decisions != [] or @step.answers != []} class="border-l-2 pl-3">
          <p class="text-xs font-medium text-muted-foreground">Decided</p>
          <ul data-decisions class="space-y-1">
            <li :for={decision <- @first} class="wrap-anywhere">{decision.text}</li>
            <li :for={question <- @step.answers} class="wrap-anywhere">
              {question.parts["question"]} <span class="font-medium">You: {question.answer}</span>
            </li>
          </ul>
        </div>
        <p :if={@proof} data-proof class="flex items-start gap-1.5 wrap-anywhere">
          <.lucide
            name={if @proof.missing == 0, do: "lucide-check", else: "lucide-circle-x"}
            class="mt-0.5 shrink-0"
          />
          <span>
            Proof for commit <code>{@proof.commit}</code>: {conditions(@proof)}
          </span>
        </p>
        <details
          :if={more?(@step, @handoff, @proof)}
          id={@id <> "-more"}
          phx-mounted={JS.ignore_attributes("open")}
        >
          <summary class="cursor-pointer text-xs text-muted-foreground">
            {more(length(@more))}
          </summary>
          <div class="mt-2 space-y-3 text-xs wrap-anywhere">
            <ul :if={@step.decisions != []} class="space-y-2">
              <li :for={decision <- @step.decisions}>
                <p class="font-medium">{decision.text}</p>
                <p :if={decision.reason}>Why: {decision.reason}</p>
                <p :if={decision.options != []}>
                  Other options: {Enum.join(decision.options, "; ")}
                </p>
                <p :if={decision.evidence != []}>Evidence: {Enum.join(decision.evidence, ", ")}</p>
              </li>
            </ul>
            <.lines
              title="Criteria"
              lines={for c <- list(@handoff["criteria"]), do: "#{c["id"]}: #{c["text"]}"}
            />
            <.lines title="Evidence" lines={@handoff["evidence"] |> list() |> Enum.map(&evidence/1)} />
            <.lines title="Findings" lines={@handoff["findings"] |> list() |> Enum.map(&finding/1)} />
            <.lines title="Files" lines={list(@handoff["files"])} />
            <.lines title="Proof" lines={if @proof, do: @proof.conditions, else: []} />
            <.lines
              title="Tries"
              lines={
                if tl(@step.tries) != [],
                  do: for({label, try} <- @step.tries, do: "#{label}: #{word(try)}"),
                  else: []
              }
            />
          </div>
        </details>
      </div>
    </li>
    """
  end

  attr :title, :string, required: true
  attr :lines, :list, required: true

  defp lines(assigns) do
    ~H"""
    <div :if={@lines != []}>
      <p class="font-medium">{@title}</p>
      <ul class="list-disc pl-4">
        <li :for={line <- @lines}>{line}</li>
      </ul>
    </div>
    """
  end

  # A program or the owner has the same states as Claude, but not always the same words.
  defp state(%{state: "waits", attempt: %{kind: "owner"}}),
    do: {"waits for you", "lucide-circle-question-mark", @amber}

  defp state(%{state: state, attempt: %{kind: "fix"}}) when state in ~w(starting working),
    do: {"corrects a failure", "lucide-loader-circle motion-safe:animate-spin", @blue}

  # The program starts again after its correction.
  defp state(%{state: "done", attempt: %{kind: "fix"}}),
    do: {"corrected", "lucide-circle-check", @blue}

  defp state(step), do: Map.fetch!(@states, step.state)

  defp word(attempt) do
    {name, _, _} = state(%{state: attempt.state, attempt: attempt})
    if attempt.old, do: "#{name}, and then started again by you", else: name
  end

  defp more?(step, handoff, proof) do
    step.decisions != [] or proof != nil or match?([_, _ | _], step.tries) or
      Enum.any?(~w(criteria evidence findings files), &(list(handoff[&1]) != []))
  end

  defp proof(%{proof: %{"conditions" => [_ | _] = conditions} = proof}) do
    %{
      commit: String.slice(proof["commit"] || "", 0, 7),
      owner?: proof["owner"] == true,
      missing: Enum.count(conditions, &(!&1["ok"])),
      conditions:
        for condition <- conditions do
          name = @conditions[condition["name"]] || condition["name"]
          if condition["ok"], do: "Yes: #{name}", else: "No: #{name}. #{condition["text"]}"
        end
    }
  end

  defp proof(_attempt), do: nil

  defp conditions(%{conditions: conditions, missing: missing, owner?: owner?}) do
    count = length(conditions)

    text =
      if missing == 0,
        do: "all #{count} conditions are true",
        else: "#{missing} of #{count} conditions are not true"

    if owner?, do: text <> ", and you said yes", else: text
  end

  defp more(0), do: "Reasons and evidence"
  defp more(1), do: "1 more decision, reasons, and evidence"
  defp more(count), do: "#{count} more decisions, reasons, and evidence"

  defp evidence(%{"criterion" => id} = evidence),
    do: "#{id}: #{evidence["test"] || evidence["command"] || evidence["text"]}"

  defp evidence(%{} = evidence),
    do: evidence["test"] || evidence["command"] || evidence["text"] || ""

  defp evidence(text), do: to_string(text)

  defp finding(finding),
    do: "#{if finding["open"], do: "Open", else: "Closed"}: #{finding["text"]}"

  defp list(values) when is_list(values), do: values
  defp list(_), do: []

  defp names(steps), do: Enum.map_join(steps, ", ", &"#{&1.number}. #{&1.name}")

  defp clock(at), do: at |> local_time() |> String.slice(-5, 5)
end
