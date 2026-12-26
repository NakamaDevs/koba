defmodule KobaWeb.QuestionComponents do
  @moduledoc """
  The decision that an agent needs, with its answers. `KobaWeb.WorkHook` handles the events. See
  `docs/specs/k21-questions.md`.
  """
  use Phoenix.Component
  use SaladUI

  import KobaWeb.CoreComponents, only: [lucide: 1]
  import KobaWeb.WorkComponents, only: [agent_text: 1, terminal: 1]

  alias Koba.Work
  alias Koba.Work.Question
  alias Phoenix.LiveView.JS

  @doc "The callout for an agent that waits for a decision. `asking` is from `Koba.Work.asking/0`."
  attr :asking, :map, required: true
  attr :work, :map, required: true

  def decision(assigns) do
    %{run: run, questions: questions} = assigns.asking
    steps? = run.mode == "steps"

    assigns =
      assign(assigns,
        run: run,
        questions: questions,
        # In a run with steps, each answer counts at once.
        many?: length(questions) > 1 and not steps?,
        all?: length(questions) > 1 and steps?,
        # The first step that needs an answer, when Koba still works on an earlier one.
        until:
          if(steps? and run.state in ~w(starting working),
            do: questions |> Enum.map(& &1.needed_step) |> Enum.min(fn -> nil end)
          ),
        ready: Enum.count(questions, & &1.selected)
      )

    ~H"""
    <.card
      id="decision"
      role="region"
      aria-labelledby="decision-title"
      tabindex="-1"
      class="border-2 border-amber-500 outline-none dark:border-amber-500/70"
    >
      <.card_header class="rounded-t-xl bg-amber-50 px-4 py-3 sm:px-6 dark:bg-amber-950/40">
        <.card_title
          id="decision-title"
          class="flex items-center gap-2 text-base text-amber-900 dark:text-amber-200"
        >
          <.lucide name="lucide-circle-question-mark" class="size-5 shrink-0" />
          {if @until, do: "Koba has a question", else: "Your decision is needed"}
        </.card_title>
      </.card_header>
      <.card_content class="space-y-6 p-4 sm:p-6">
        <p :if={@many?} id="decision-count" role="status" class="text-sm text-muted-foreground">
          {@ready} of {length(@questions)} questions have an answer. Koba sends all answers with the
          last one.
        </p>
        <p :if={@until} id="decision-until" class="text-sm">
          Koba still works. It waits for your answer only before step {@until}.
        </p>
        <div :if={@all?} class="flex flex-wrap items-center gap-3">
          <.button
            :if={@work.allowed?}
            id="accept-all"
            phx-click="work-accept"
            phx-value-id={@run.id}
          >
            <.lucide name="lucide-check" class="mr-2" /> Accept all recommendations
          </.button>
          <span class="text-sm text-muted-foreground">
            {length(@questions)} questions. Each answer counts at once.
          </span>
        </div>
        <.question
          :for={question <- @questions}
          :key={question.id}
          question={question}
          many?={@many?}
          run={@run}
          allowed?={@work.allowed?}
        />
        <.terminal_question :if={@questions == []} run={@run} work={@work} />
        <p :if={!@work.allowed?} class="text-sm text-muted-foreground">
          Koba does not know you, so you cannot answer here. Open it on the computer of Koba, or sign
          in to Tailscale as a person.
        </p>
      </.card_content>
    </.card>
    """
  end

  attr :question, :map, required: true
  attr :run, :map, required: true
  attr :many?, :boolean, required: true
  attr :allowed?, :boolean, required: true

  defp question(assigns) do
    question = assigns.question

    assigns =
      assign(assigns,
        id: "question-#{question.id}",
        parts: question.parts,
        answers: question |> Question.answers() |> Enum.with_index(1),
        own: question.selected && question.selected not in Question.names(question)
      )

    ~H"""
    <section
      id={@id}
      aria-labelledby={@id <> "-title"}
      class="space-y-5 not-last:border-b not-last:pb-6"
    >
      <div class="space-y-1.5">
        <h4
          id={@id <> "-title"}
          class="text-xl font-semibold tracking-tight wrap-anywhere sm:text-2xl"
        >
          {@parts["question"]}
        </h4>
        <p class="text-sm wrap-anywhere">
          <span class="font-medium">Why now:</span> {@parts["why_now"]}
        </p>
      </div>

      <ul class="space-y-3" aria-label="Answers">
        <.answer
          :for={{answer, index} <- @answers}
          id={"#{@id}-#{index}"}
          answer={answer}
          question={@question}
          reason={
            if(answer["name"] == @parts["recommended"]["answer"], do: @parts["recommended"]["reason"])
          }
          many?={@many?}
          allowed?={@allowed?}
        />
      </ul>

      <p :if={@own} data-own-answer class="text-sm wrap-anywhere">
        <.lucide name="lucide-check" class="mr-1" />
        <span class="font-medium">Your own answer:</span> {@question.selected}
      </p>

      <div class="space-y-3 text-sm">
        <details id={@id <> "-context"} phx-mounted={JS.ignore_attributes("open")}>
          <summary class="cursor-pointer font-medium">
            Context
          </summary>
          <ul class="mt-2 list-disc space-y-2 pl-5">
            <li :for={fact <- @parts["facts"]} class="wrap-anywhere">
              {fact["text"]} <.source fact={fact} repository={@run.repository} />
            </li>
          </ul>
          <dl class="mt-3 space-y-1 wrap-anywhere">
            <div>
              <dt class="inline font-medium">Waits:</dt>
              <dd class="inline">{@parts["waits"]}</dd>
            </div>
            <div>
              <dt class="inline font-medium">Continues:</dt>
              <dd class="inline">{@parts["continues"]}</dd>
            </div>
          </dl>
        </details>
        <details :if={@allowed?} id={@id <> "-other"} phx-mounted={JS.ignore_attributes("open")}>
          <summary class="cursor-pointer font-medium">Other answer</summary>
          <form id={@id <> "-form"} phx-submit="work-answer" class="mt-2 space-y-2">
            <input type="hidden" name="question" value={@question.id} />
            <input type="hidden" name="button" value={@id <> "-send"} />
            <%!-- The browser owns this text, so a change of the run does not remove it. --%>
            <div id={@id <> "-text"} phx-update="ignore">
              <.textarea
                id={@id <> "-words"}
                name="answer"
                value=""
                rows="3"
                aria-label={"Other answer to: " <> @parts["question"]}
              />
            </div>
            <.button
              id={@id <> "-send"}
              type="submit"
              size="sm"
              variant="outline"
              phx-disable-with="Sending…"
            >
              {if @many?, do: "Use this answer", else: "Send this answer"}
            </.button>
          </form>
        </details>
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :answer, :map, required: true
  attr :question, :map, required: true
  attr :reason, :string, required: true
  attr :many?, :boolean, required: true
  attr :allowed?, :boolean, required: true

  defp answer(assigns) do
    assigns = assign(assigns, :selected?, assigns.question.selected == assigns.answer["name"])

    ~H"""
    <li data-answer={@answer["name"]}>
      <%!-- No phx-disable-with: it puts back only the text of a button, and not its elements.
      LiveView ignores a second click until the first one has its result. --%>
      <.button
        :if={@allowed?}
        id={@id}
        variant="outline"
        class={
          Enum.join([box(@reason, @selected?), "cursor-pointer phx-click-loading:opacity-60"], " ")
        }
        phx-click="work-answer"
        phx-value-question={@question.id}
        phx-value-answer={@answer["name"]}
        phx-value-button={@id}
        aria-labelledby={@id <> "-name"}
        aria-describedby={@id <> "-result"}
        aria-pressed={@many? && to_string(@selected?)}
      >
        <.answer_text id={@id} answer={@answer} reason={@reason} />
        <.lucide
          name={
            cond do
              @selected? -> "lucide-circle-check"
              @many? -> "lucide-circle"
              true -> "lucide-arrow-right"
            end
          }
          class="size-5 shrink-0 self-center phx-click-loading:hidden"
        />
        <.lucide
          name="lucide-loader-circle"
          class="hidden size-5 shrink-0 self-center motion-safe:animate-spin phx-click-loading:block"
        />
      </.button>
      <div :if={!@allowed?} class={["rounded-md border", box(@reason, @selected?)]}>
        <.answer_text id={@id} answer={@answer} reason={@reason} />
      </div>
    </li>
    """
  end

  defp box(reason, selected?) do
    Enum.join(
      [
        "flex h-auto w-full items-start justify-between gap-4 p-4 text-left font-normal whitespace-normal",
        if(reason,
          do:
            "border-2 border-emerald-600 bg-emerald-50 hover:bg-emerald-100 dark:border-emerald-500 dark:bg-emerald-950/40 dark:hover:bg-emerald-950/70"
        ),
        if(selected?, do: "ring-2 ring-foreground")
      ],
      " "
    )
  end

  attr :id, :string, required: true
  attr :answer, :map, required: true
  attr :reason, :string, required: true

  # A button can have only elements such as a span.
  defp answer_text(assigns) do
    ~H"""
    <span class="min-w-0 space-y-1 text-sm wrap-anywhere">
      <span class="flex flex-wrap items-center gap-x-3 gap-y-1">
        <span id={@id <> "-name"} class="text-base font-semibold">{@answer["name"]}</span>
        <span
          :if={@reason}
          class="rounded-full bg-emerald-700 px-2.5 py-0.5 text-xs font-semibold text-white dark:bg-emerald-300 dark:text-emerald-950"
        >
          Recommended
        </span>
      </span>
      <span id={@id <> "-result"} class="block space-y-1">
        <span class="block">
          {@answer["result"]}
          <span :if={!@answer["can_undo"]} class="font-medium text-red-700 dark:text-red-400">
            You cannot undo this.
          </span>
        </span>
        <span :if={@reason} class="block"><span class="font-medium">Why:</span> {@reason}</span>
      </span>
    </span>
    """
  end

  attr :fact, :map, required: true
  attr :repository, :string, required: true

  defp source(assigns) do
    assigns = assign(assigns, :url, address(assigns.fact, assigns.repository))

    ~H"""
    <a
      :if={@url}
      href={@url}
      target="_blank"
      rel="noopener noreferrer"
      class="underline underline-offset-4"
    >
      {@fact["file"] || URI.parse(@url).host}
    </a>
    <span :if={!@url && @fact["file"]} class="text-muted-foreground">
      <code>{@fact["file"]}</code>, only in the worktree
    </span>
    """
  end

  defp address(%{"file" => file, "commit" => commit}, repository) do
    path = URI.encode(file, &(URI.char_unreserved?(&1) or &1 == ?/))
    "https://github.com/#{repository}/blob/#{commit}/#{path}"
  end

  # A question of Koba itself is about this page, and its address has no host.
  defp address(%{"url" => "https://" <> _ = url}, _repository), do: url
  defp address(_fact, _repository), do: nil

  # The words of Claude Code are in the terminal, and Koba has only a short text about them.
  attr :run, :map, required: true
  attr :work, :map, required: true

  defp terminal_question(assigns) do
    assigns = assign(assigns, :trust?, Work.trust?(assigns.work.screens[assigns.run.id]))

    ~H"""
    <div class="space-y-4">
      <div :if={@run.message} class="text-lg font-semibold"><.agent_text text={@run.message} /></div>
      <.terminal run={@run} work={@work} />
      <div :if={@trust?} class="space-y-2 text-sm">
        <p>
          Claude Code asks this one time for each repository. Say yes only if you trust its files,
          because they can run code.
        </p>
        <.button :if={@work.allowed?} size="sm" phx-click="work-trust" phx-value-id={@run.id}>
          Yes, I trust this repository
        </.button>
      </div>
      <p :if={!@trust?} class="text-sm">
        The question is in the terminal. Show it, and answer with a key.
      </p>
    </div>
    """
  end

  @doc "The question of an agent in one line, for a list."
  attr :asking, :map, default: nil

  def question_line(assigns) do
    ~H"""
    <.link
      :if={@asking}
      navigate={"/tickets/#{@asking.run.repository}/#{@asking.run.number}"}
      data-question-line
      class="flex max-w-full min-w-0 items-center gap-1.5 text-sm font-medium text-amber-700 underline-offset-4 hover:underline dark:text-amber-400"
    >
      <.lucide name="lucide-circle-question-mark" class="size-4 shrink-0" />
      <span class="truncate">{KobaWeb.Markdown.plain(hd(@asking.texts))}</span>
      <span :if={tl(@asking.texts) != []} class="shrink-0">and {length(@asking.texts) - 1} more</span>
    </.link>
    """
  end
end
