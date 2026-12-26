defmodule KobaWeb.SessionComponents do
  @moduledoc """
  The parts of the page of an agent session. Each text comes from a transcript and is untrusted:
  only `KobaWeb.Markdown` makes HTML of it.
  """
  use Phoenix.Component
  use SaladUI

  import KobaWeb.CoreComponents, only: [lucide: 1, number: 1, plural: 2, plural: 3]
  import KobaWeb.WorkComponents, only: [agent_text: 1]

  alias Koba.Tasks

  @files 100

  @doc "The sum of the tokens as a short text."
  def token_count(tokens) do
    case tokens |> Map.values() |> Enum.sum() do
      sum when sum >= 999_950 -> "#{Float.round(sum / 1_000_000, 1)}M tokens"
      sum when sum >= 1000 -> "#{Float.round(sum / 1000, 1)}k tokens"
      sum -> plural(sum, "token")
    end
  end

  def clock(time, format \\ "%H:%M:%S")
  def clock(nil, _format), do: nil

  def clock(time, format),
    do: time |> Tasks.Schedule.to_local() |> Calendar.strftime(format)

  @doc "One checkbox of the filters, with the number of its entries."
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :count, :integer, required: true
  attr :on, :boolean, required: true

  def filter(assigns) do
    ~H"""
    <label class="flex cursor-pointer items-center gap-2 py-1">
      <input
        type="checkbox"
        id={"filter-" <> @name}
        value="on"
        checked={@on}
        phx-click="filter"
        phx-value-name={@name}
      />
      <span class="grow">{@label}</span>
      <span class="tabular-nums text-muted-foreground" data-count={@name}>{@count}</span>
    </label>
    """
  end

  @doc "The tickets of a commit. A ticket that Koba and the tracker do not have is only a text."
  attr :tickets, :list, required: true
  attr :links, :map, required: true

  def ticket_links(assigns) do
    ~H"""
    <%= for ticket <- @tickets do %>
      <a
        :if={@links[ticket]}
        href={@links[ticket]}
        data-ticket={ticket}
        class="font-medium underline underline-offset-4"
      >{ticket_name(ticket)}</a>
      <span :if={!@links[ticket]} data-ticket={ticket}>{ticket_name(ticket)}</span>
    <% end %>
    """
  end

  defp ticket_name(ticket) do
    case Integer.parse(ticket) do
      {number, ""} -> number(number)
      _ -> ticket
    end
  end

  @doc """
  One entry of the timeline. `path` is its number, or the number of its subagent and its own. An
  open subagent has the page of its entries in `inside`: `:loading`, `{:ok, page}`, or
  `{:error, kind}`.
  """
  attr :id, :string, required: true
  attr :item, :map, required: true
  attr :parent, :integer, default: nil, doc: "the number of the subagent of this entry"
  attr :links, :map, default: %{}

  def entry(%{item: %{kind: :checkpoint}} = assigns) do
    assigns = assign(assigns, limit: @files)

    ~H"""
    <article
      id={@id}
      tabindex="-1"
      data-kind="checkpoint"
      class="scroll-mt-4 rounded-md border border-dashed px-4 py-3 text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring"
    >
      <div class="flex flex-wrap items-center gap-x-3 gap-y-1">
        <span class="inline-flex items-center gap-1.5 font-medium">
          <.lucide name="lucide-milestone" class="size-3.5" /> Checkpoint {@item.order}
        </span>
        <span class="tabular-nums text-muted-foreground">
          {clock(@item.time, "%Y-%m-%d %H:%M")}
        </span>
        <span :for={commit <- @item.commits} class="inline-flex flex-wrap gap-x-2">
          <span>Commit <code data-commit>{String.slice(commit.sha, 0, 7)}</code></span>
          <.ticket_links tickets={commit.tickets} links={@links} />
        </span>
        <span :if={@item.commits == []} class="text-muted-foreground">No commit names it</span>
      </div>
      <details :if={@item.files != []} class="mt-2">
        <summary class="cursor-pointer text-muted-foreground">
          {plural(length(@item.files), "changed file")}
        </summary>
        <ul class="mt-1 space-y-0.5 font-mono break-all" data-files>
          <li :for={file <- Enum.take(@item.files, @limit)}>{file}</li>
          <li :if={length(@item.files) > @limit}>and {length(@item.files) - @limit} more</li>
        </ul>
      </details>
    </article>
    """
  end

  def entry(%{item: %{kind: kind}} = assigns) when kind in [:tool, :subagent] do
    ~H"""
    <article
      id={@id}
      tabindex="-1"
      data-kind={@item.kind}
      class="scroll-mt-4 outline-none focus-visible:ring-2 focus-visible:ring-ring rounded-md border text-sm"
    >
      <button
        type="button"
        id={@id <> "-open"}
        aria-expanded={to_string(@item.open?)}
        phx-click={if @item.open?, do: "close", else: "open"}
        phx-value-n={@item.n}
        phx-value-parent={@parent}
        class="flex w-full items-center gap-2 rounded-md px-3 py-2 text-left hover:bg-muted"
      >
        <.lucide
          name={if @item.open?, do: "lucide-chevron-down", else: "lucide-chevron-right"}
          class="size-3.5 shrink-0 text-muted-foreground"
        />
        <.lucide :if={@item.kind == :subagent} name="lucide-bot" class="size-3.5 shrink-0" />
        <span class="shrink-0 font-medium max-w-40 truncate">{@item.tool}</span>
        <span class="min-w-0 grow truncate font-mono text-xs text-muted-foreground">
          {@item.about}
        </span>
        <span class="shrink-0 text-xs tabular-nums text-muted-foreground">{clock(@item.time)}</span>
      </button>
      <div :if={@item.open?} class="space-y-3 border-t p-3">
        <.raw label="Input" name="input" part={@item.input} inside?={@parent != nil} />
        <p :if={!@item.result} class="text-xs text-muted-foreground" data-part="no-result">
          The transcript has no result for this call.
        </p>
        <.raw
          :if={@item.result}
          label={if @item.error?, do: "Result, an error", else: "Result"}
          name="result"
          part={@item.result}
          inside?={@parent != nil}
        />
        <.inside :if={@item[:inside]} id={@id} n={@item.n} inside={@item.inside} />
      </div>
    </article>
    """
  end

  def entry(assigns) do
    ~H"""
    <article
      id={@id}
      tabindex="-1"
      data-kind={@item.kind}
      class={[
        "space-y-2 rounded-lg px-4 py-3 scroll-mt-4 outline-none focus-visible:ring-2 focus-visible:ring-ring",
        @item.kind == :prompt && "border bg-muted",
        @item.kind == :runtime && "border text-muted-foreground"
      ]}
    >
      <div class="flex items-center gap-2 text-xs text-muted-foreground">
        <span class="font-medium text-foreground">{heading(@item.kind)}</span>
        <span class="tabular-nums">{clock(@item.time)}</span>
      </div>
      <div
        :if={@item.thinking.text != ""}
        data-part="thinking"
        class="border-l-2 pl-3 text-muted-foreground"
      >
        <p class="text-xs font-medium">Thinking</p>
        <.agent_text text={@item.thinking.text} />
        <.cut :if={@item.thinking.cut?} inside?={@parent != nil} />
      </div>
      <div :if={@item.text != ""} data-part="text">
        <pre
          :if={@item.kind == :runtime}
          class="max-h-96 overflow-auto font-mono text-xs break-words whitespace-pre-wrap"
          phx-no-format
        >{@item.text}</pre>
        <.agent_text :if={@item.kind != :runtime} text={@item.text} />
        <.cut :if={@item.cut?} inside?={@parent != nil} />
      </div>
      <p
        :if={@item.text == "" and @item.thinking.text == "" and @item.images == 0}
        data-part="empty"
        class="text-xs text-muted-foreground"
      >
        {if @item.kind == :response, do: "Only tool calls, no text", else: "No text"}
      </p>
      <.images count={@item.images} />
    </article>
    """
  end

  defp heading(:prompt), do: "Prompt"
  defp heading(:response), do: "Response"
  defp heading(:runtime), do: "Runtime message"

  attr :label, :string, required: true
  attr :name, :string, required: true
  attr :part, :map, required: true
  attr :inside?, :boolean, required: true

  defp raw(assigns) do
    ~H"""
    <div class="space-y-1" data-part={@name}>
      <p class="text-xs font-medium">{@label}</p>
      <pre
        :if={@part.text != ""}
        tabindex="0"
        class="max-h-96 overflow-auto rounded-md bg-muted p-3 font-mono text-xs break-words whitespace-pre-wrap"
        phx-no-format
      >{@part.text}</pre>
      <p
        :if={@part.text == "" and (@part[:images] || 0) == 0}
        class="text-xs text-muted-foreground"
      >
        It has no text.
      </p>
      <.images count={@part[:images] || 0} />
      <.cut :if={@part.cut?} inside?={@inside?} />
    </div>
    """
  end

  attr :count, :integer, required: true

  defp images(assigns) do
    ~H"""
    <p :for={_ <- 1..@count//1} data-part="image" class="text-xs text-muted-foreground">
      Image, not shown
    </p>
    """
  end

  attr :inside?, :boolean, required: true

  defp cut(assigns) do
    ~H"""
    <p data-part="cut" class="text-xs text-muted-foreground">
      This is only the first 64 KB. {if @inside?,
        do: "The download does not have the text of a subagent.",
        else: "The download has the rest."}
    </p>
    """
  end

  attr :id, :string, required: true
  attr :n, :integer, required: true
  attr :inside, :any, required: true

  defp inside(%{inside: {:ok, _}} = assigns) do
    assigns = assign(assigns, page: elem(assigns.inside, 1))

    ~H"""
    <section class="space-y-3 border-l-2 pl-3" data-part="subagent" aria-label="Subagent">
      <p class="text-xs font-medium">The work of the subagent</p>
      <.button
        :if={@page.earlier > 0}
        type="button"
        size="sm"
        variant="outline"
        phx-click="inside"
        phx-value-n={@n}
        phx-value-before={hd(@page.items).n}
      >
        {plural(@page.earlier, "earlier entry", "earlier entries")}
      </.button>
      <.entry
        :for={item <- @page.items}
        id={"#{@id}-#{item.n}"}
        item={item}
        parent={@n}
      />
      <.button
        :if={@page.later > 0}
        type="button"
        size="sm"
        variant="outline"
        phx-click="inside"
        phx-value-n={@n}
        phx-value-from={List.last(@page.items).n + 1}
      >
        {plural(@page.later, "later entry", "later entries")}
      </.button>
      <p :if={@page.items == []} class="text-xs text-muted-foreground">It has no entry.</p>
    </section>
    """
  end

  defp inside(assigns) do
    ~H"""
    <p data-part="subagent" role="status" class="text-xs text-muted-foreground">
      {case @inside do
        :loading -> "Koba reads the transcript of the subagent."
        {:error, :absent} -> "The transcript of this subagent is not in the checkpoint."
        {:error, :missing} -> "The transcript of this subagent is not on this computer."
        {:error, _kind} -> "Koba cannot read the transcript of this subagent."
      end}
    </p>
    """
  end
end
