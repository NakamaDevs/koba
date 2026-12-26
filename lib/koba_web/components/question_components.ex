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
    questions = assigns.asking.questions

    assigns =
      assign(assigns,
        run: assigns.asking.run,
        questions: questions,
        many?: length(questions) > 1,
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
      <.card_header class="flex-row flex-wrap items-center justify-between gap-x-4 gap-y-1 space-y-0 rounded-t-xl bg-amber-50 px-4 py-3 sm:px-6 dark:bg-amber-950/40">
        <.card_title
          id="decision-title"
          class="flex items-center gap-2 text-base text-amber-900 dark:text-amber-200"
        >
          <.lucide name="lucide-circle-question-mark" class="size-5 shrink-0" />
          Your decision is needed
        </.card_title>
        <span :if={@run.step} class="text-sm text-amber-900 dark:text-amber-200">
          Step {@run.step} of 20
        </span>
      </.card_header>
      <.card_content class="space-y-6 p-4 sm:p-6">
        <p :if={@many?} id="decision-count" role="status" class="text-sm text-muted-foreground">
          {@ready} of {length(@questions)} questions have an answer. Koba sends all answers with the
          last one.
        </p>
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

      <dl class="space-y-1 text-sm wrap-anywhere">
        <div>
          <dt class="inline font-medium">Waits:</dt>
          <dd class="inline">{@parts["waits"]}</dd>
        </div>
        <div>
          <dt class="inline font-medium">Continues:</dt>
          <dd class="inline">{@parts["continues"]}</dd>
        </div>
      </dl>

      <div class="space-y-3 text-sm">
        <details id={@id <> "-context"} phx-mounted={JS.ignore_attributes("open")}>
          <summary class="cursor-pointer font-medium">
            Context ({KobaWeb.CoreComponents.plural(length(@parts["facts"]), "fact")})
          </summary>
          <ul class="mt-2 list-disc space-y-2 pl-5">
            <li :for={fact <- @parts["facts"]} class="wrap-anywhere">
              {fact["text"]} <.source fact={fact} repository={@run.repository} />
            </li>
          </ul>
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
    <li
      data-answer={@answer["name"]}
      class={[
        "grid gap-x-5 gap-y-2 rounded-lg border p-3 sm:grid-cols-[13rem_minmax(0,1fr)] sm:p-4",
        @reason && "border-emerald-600/50 bg-emerald-50/60 dark:bg-emerald-950/25",
        @selected? && "ring-2 ring-foreground"
      ]}
    >
      <div class="min-w-0">
        <.button
          :if={@allowed?}
          id={@id}
          variant={if @reason, do: "default", else: "outline"}
          class="h-auto min-h-10 w-full whitespace-normal wrap-anywhere"
          phx-click="work-answer"
          phx-value-question={@question.id}
          phx-value-answer={@answer["name"]}
          phx-value-button={@id}
          phx-disable-with="Sending…"
          aria-describedby={@id <> "-result"}
          aria-pressed={@many? && to_string(@selected?)}
        >
          {@answer["name"]}
        </.button>
        <p :if={!@allowed?} class="font-medium wrap-anywhere">{@answer["name"]}</p>
      </div>
      <div id={@id <> "-result"} class="space-y-1.5 self-center text-sm wrap-anywhere">
        <.badge
          :if={@reason}
          class="border-transparent bg-emerald-700 text-white hover:bg-emerald-700 dark:bg-emerald-300 dark:text-emerald-950"
        >
          Recommended
        </.badge>
        <p>
          {@answer["result"]}
          <span :if={@answer["can_undo"]} class="text-muted-foreground">You can undo this.</span>
          <span :if={!@answer["can_undo"]} class="font-medium text-red-700 dark:text-red-400">
            You cannot undo this.
          </span>
        </p>
        <p :if={@reason}><span class="font-medium">Why:</span> {@reason}</p>
        <p :if={@selected?} class="font-medium"><.lucide name="lucide-check" /> Selected</p>
      </div>
    </li>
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
    <span :if={!@url} class="text-muted-foreground">
      <code>{@fact["file"]}</code>, only in the worktree
    </span>
    """
  end

  defp address(%{"file" => file, "commit" => commit}, repository) do
    path = URI.encode(file, &(URI.char_unreserved?(&1) or &1 == ?/))
    "https://github.com/#{repository}/blob/#{commit}/#{path}"
  end

  defp address(fact, _repository), do: fact["url"]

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
