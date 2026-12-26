defmodule KobaWeb.PlanComponents do
  @moduledoc "The form for an idea, and the drafts. `KobaWeb.PlanLive` handles the events."
  use Phoenix.Component
  use SaladUI

  import KobaWeb.CoreComponents, only: [lucide: 1, local_time: 1, plural: 2]
  import KobaWeb.WorkComponents, only: [work_button: 1]

  alias Koba.Planner

  @select "h-9 rounded-md border border-input bg-background px-3 text-sm"

  attr :repositories, :list, required: true, doc: "the ones with a clone, for the form"
  attr :missing, :list, required: true, doc: "the selected ones without a clone"
  attr :many?, :boolean, required: true, doc: "whether a plan shows its repository"
  attr :plans, :list, required: true
  attr :targets, :map, required: true
  attr :parts, :map, required: true, doc: "the names of the parts of each repository"
  attr :texts, :map, required: true
  attr :tickets, :list, required: true
  attr :work, :map, required: true

  def planner(assigns) do
    assigns = assign(assigns, :select, @select)

    ~H"""
    <.card id="planner">
      <.card_header>
        <.card_title class="text-lg">Plan new work</.card_title>
        <.card_description>
          Write an idea. Koba reads the repository and makes drafts with a spec and a plan.
          Nothing goes to a tracker before you add it.
        </.card_description>
      </.card_header>
      <.card_content class="space-y-6">
        <p :if={@missing != [] or @repositories == []} id="no-clones" class="text-sm break-words">
          Koba found no clone of {if @missing == [],
            do: "a repository",
            else: Enum.join(@missing, ", ")} on this computer. The model reads the clone, so it cannot
          plan without one.
        </p>
        <form
          :if={@work.allowed? and @repositories != []}
          id="plan-form"
          phx-change="plan-text"
          phx-submit="plan-start"
          class="space-y-3"
        >
          <input type="hidden" name="record" value="new" />
          <label for="plan-prompt" class="text-sm font-medium">
            What do you want to build or change?
          </label>
          <.textarea
            id="plan-prompt"
            name="text"
            value={@texts["new"] || ""}
            rows="3"
            phx-debounce="300"
          />
          <div class="flex flex-wrap items-center gap-3">
            <select
              :if={length(@repositories) > 1}
              name="repository"
              aria-label="Repository"
              class={[@select, "max-w-full"]}
            >
              <option value="">Select a repository</option>
              <option
                :for={name <- @repositories}
                value={name}
                selected={name == @texts["repository"]}
              >
                {name}
              </option>
            </select>
            <%= if length(@repositories) == 1 do %>
              <input type="hidden" name="repository" value={hd(@repositories)} />
              <span class="min-w-0 text-sm break-all">{hd(@repositories)}</span>
            <% end %>
            <.button type="submit" size="sm">
              <.lucide name="lucide-sparkles" class="mr-2" /> Make drafts
            </.button>
          </div>
        </form>
        <p :if={!@work.allowed?} class="text-sm text-muted-foreground">
          Koba does not know you, so you can only read the plans here.
        </p>

        <.plan
          :for={plan <- @plans}
          plan={plan}
          targets={@targets[plan.repository] || []}
          parts={@parts[plan.repository] || []}
          many?={@many?}
          text={@texts[to_string(plan.id)] || ""}
          tickets={@tickets}
          work={@work}
        />
      </.card_content>
    </.card>
    """
  end

  attr :plan, :map, required: true
  attr :targets, :list, required: true
  attr :parts, :list, required: true
  attr :many?, :boolean, required: true
  attr :text, :string, required: true
  attr :tickets, :list, required: true
  attr :work, :map, required: true

  defp plan(assigns) do
    ~H"""
    <section id={"plan-#{@plan.id}"} data-plan-state={@plan.state} class="space-y-3 border-t pt-4">
      <div class="flex items-start justify-between gap-3">
        <div class="min-w-0">
          <p :if={@many?} class="text-xs text-muted-foreground">{@plan.repository}</p>
          <h3 class="font-medium break-words whitespace-pre-line">{@plan.prompt}</h3>
          <p class="text-xs text-muted-foreground">
            {summary(@plan)}
          </p>
        </div>
        <.button
          :if={@work.allowed? and @plan.state != "works"}
          variant="ghost"
          size="sm"
          phx-click="plan-close"
          phx-value-id={@plan.id}
          data-confirm="Remove this plan from Koba? Its drafts go away. Tickets in the tracker stay."
        >
          Remove
        </.button>
      </div>

      <p
        :if={@plan.state == "works"}
        class="flex items-center gap-2 text-sm text-blue-600 dark:text-blue-400"
      >
        <.lucide name="lucide-loader-circle motion-safe:animate-spin" class="size-4" />
        The model reads the repository and writes the drafts. This can take some minutes.
      </p>
      <p
        :if={@plan.message}
        class={["text-sm", @plan.state == "failed" && "text-red-700 dark:text-red-400"]}
      >
        {@plan.message}
      </p>

      <.item
        :for={item <- @plan.items}
        item={item}
        targets={@targets}
        parts={@parts}
        ticket={ticket(item, @plan, @tickets)}
        busy?={@plan.state == "works"}
        work={@work}
      />

      <form
        :if={@work.allowed? and @plan.state != "works"}
        id={"plan-revise-#{@plan.id}"}
        phx-change="plan-text"
        phx-submit="plan-revise"
        class="space-y-2"
      >
        <input type="hidden" name="record" value={@plan.id} />
        <label for={"plan-revise-text-#{@plan.id}"} class="text-sm font-medium">
          Ask for a change of these drafts
        </label>
        <.textarea
          id={"plan-revise-text-#{@plan.id}"}
          name="text"
          value={@text}
          rows="2"
          phx-debounce="300"
        />
        <.button type="submit" variant="outline" size="sm">
          {if @plan.state == "failed", do: "Try again", else: "Change the drafts"}
        </.button>
      </form>
    </section>
    """
  end

  attr :item, :map, required: true
  attr :targets, :list, required: true
  attr :parts, :list, required: true
  attr :ticket, :map, required: true
  attr :busy?, :boolean, required: true
  attr :work, :map, required: true

  defp item(%{item: %{state: "draft"}} = assigns) do
    # A part that does not exist now is here until the owner removes it.
    parts = Enum.uniq(assigns.parts ++ assigns.item.parts)
    assigns = assign(assigns, select: @select, parts: parts)

    ~H"""
    <form
      id={"plan-item-#{@item.id}"}
      data-item-state="draft"
      phx-change="plan-edit"
      phx-submit="plan-add"
      class="space-y-3 rounded-lg border p-4"
    >
      <fieldset disabled={@busy? or !@work.allowed?} class="space-y-3">
        <input type="hidden" name="record" value={@item.id} />
        <.input
          id={"plan-title-#{@item.id}"}
          name="title"
          value={@item.title}
          phx-debounce="600"
          aria-label="Title"
          class="font-medium"
        />
        <details
          id={"plan-more-#{@item.id}"}
          phx-mounted={Phoenix.LiveView.JS.ignore_attributes("open")}
        >
          <summary class="cursor-pointer text-sm">Spec and plan</summary>
          <div class="mt-3 grid gap-3 lg:grid-cols-2">
            <label class="block space-y-1 text-sm">
              <span class="font-medium">Spec</span>
              <.textarea
                id={"plan-spec-#{@item.id}"}
                name="spec"
                value={@item.spec}
                rows="16"
                phx-debounce="600"
                class="font-mono text-xs"
              />
            </label>
            <label class="block space-y-1 text-sm">
              <span class="font-medium">Plan</span>
              <.textarea
                id={"plan-plan-#{@item.id}"}
                name="plan"
                value={@item.plan_text}
                rows="16"
                phx-debounce="600"
                class="font-mono text-xs"
              />
            </label>
          </div>
        </details>
        <fieldset :if={@parts != []} data-parts class="space-y-2 text-sm">
          <legend class="font-medium">Parts of the repository that it changes</legend>
          <%!-- Without a selected part, the form still has the field. --%>
          <input type="hidden" name="parts[]" value="" />
          <div class="flex flex-wrap gap-x-4 gap-y-2">
            <label :for={part <- @parts} class="flex min-w-0 items-center gap-2">
              <input
                type="checkbox"
                name="parts[]"
                value={part}
                checked={part in @item.parts}
                class="shrink-0"
              />
              <span class="min-w-0 break-all">{part}</span>
            </label>
          </div>
        </fieldset>
        <div
          :if={@item.parts != @item.written_for}
          data-other-parts
          class="space-y-2 rounded-md border border-amber-500/50 p-3 text-sm"
        >
          <p role="status">
            The text of this draft is for other parts: {written_for(@item)}. You can write the drafts
            again, or add this draft as it is.
          </p>
          <.button
            type="button"
            size="sm"
            variant="outline"
            phx-click="plan-again"
            phx-value-id={@item.plan_id}
          >
            Write the drafts again
          </.button>
          <p class="text-xs text-muted-foreground">
            The model writes all drafts of this plan again. Each run costs money.
          </p>
        </div>
        <p :if={@item.error} data-item-error class="text-sm text-red-700 dark:text-red-400">
          {@item.error}
        </p>
        <div class="flex flex-wrap items-center gap-2">
          <select :if={length(@targets) > 1} name="target" aria-label="Tracker" class={@select}>
            <option
              :for={{value, name} <- @targets}
              value={value}
              selected={value == @item.target}
            >
              {name}
            </option>
          </select>
          <%= if length(@targets) == 1 do %>
            <input type="hidden" name="target" value={@targets |> hd() |> elem(0)} />
            <span class="text-xs text-muted-foreground">{@targets |> hd() |> elem(1)}</span>
          <% end %>
          <.button type="submit" size="sm" name="status" value="backlog">Add to Backlog</.button>
          <.button type="submit" size="sm" variant="outline" name="status" value="todo">
            Add to Todo
          </.button>
          <.button
            type="button"
            size="sm"
            variant="ghost"
            phx-click="plan-drop"
            phx-value-id={@item.id}
          >
            Leave out
          </.button>
        </div>
      </fieldset>
    </form>
    """
  end

  defp item(assigns) do
    ~H"""
    <div
      id={"plan-item-#{@item.id}"}
      data-item-state={@item.state}
      class="space-y-2 rounded-lg border p-4"
    >
      <div class="flex flex-wrap items-center gap-3">
        <a
          :if={@item.url}
          href={@item.url}
          class="min-w-0 flex-1 font-medium underline-offset-4 hover:underline"
        >
          {number(@item.number)} {@item.title}
        </a>
        <span :if={!@item.url} class="min-w-0 flex-1 font-medium">{@item.title}</span>
        <.badge variant="outline">{state(@item.state)}</.badge>
        <.button
          :if={@item.state == "backlog" and @work.allowed?}
          size="sm"
          variant="outline"
          phx-click="plan-todo"
          phx-value-id={@item.id}
          phx-disable-with="Moves…"
        >
          Move to Todo
        </.button>
        <.work_button :if={@ticket} ticket={@ticket} work={@work} />
        <.button
          :if={@item.state == "unsure" and @work.allowed?}
          size="sm"
          variant="ghost"
          phx-click="plan-drop"
          phx-value-id={@item.id}
        >
          Leave out
        </.button>
      </div>
      <p :if={@item.error} data-item-error class="text-sm text-amber-700 dark:text-amber-400">
        {@item.error}
      </p>
    </div>
    """
  end

  defp written_for(%{written_for: []}), do: "none"
  defp written_for(item), do: Enum.join(item.written_for, ", ")

  defp summary(plan) do
    cost =
      if plan.cost > 0,
        do: ", $#{:erlang.float_to_binary(plan.cost, decimals: 2)} at API prices",
        else: ""

    "#{local_time(plan.created_at)}, #{plural(length(plan.items), "item")}#{cost}"
  end

  # The ticket is here after Koba read the tracker again.
  defp ticket(item, plan, tickets) do
    item.number &&
      Enum.find(
        tickets,
        &(to_string(&1.number) == item.number and
            String.downcase(&1.repository) == String.downcase(plan.repository))
      )
  end

  defp number(number), do: if(number =~ ~r/\A\d+\z/, do: "#" <> number, else: number)

  defp state("writes"), do: "Koba makes the ticket"
  defp state("unsure"), do: "not sure"
  defp state("backlog"), do: "Backlog"
  defp state("todo"), do: "Todo"

  @doc "The trackers of the repositories of these plans."
  def targets(plans) do
    for name <- plans |> Enum.map(& &1.repository) |> Enum.uniq(),
        into: %{},
        do: {name, Planner.Tracker.targets(name)}
  end
end
