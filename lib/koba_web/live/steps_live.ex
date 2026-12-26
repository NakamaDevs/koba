defmodule KobaWeb.StepsLive do
  @moduledoc "What an agent does in each step, for all repositories or for one."
  use KobaWeb, :live_view

  alias Koba.{Observer, Work.Steps}

  @impl true
  def mount(_params, _session, socket) do
    names = Observer.names() |> Enum.sort_by(&String.downcase/1)
    {:ok, assign(socket, page_title: "Steps", names: names)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    repository = if params["repo"] in socket.assigns.names, do: params["repo"], else: ""
    {:noreply, assign(socket, repository: repository, steps: Steps.list(repository))}
  end

  @impl true
  def handle_event("select", %{"repo" => ""}, socket),
    do: {:noreply, push_patch(socket, to: ~p"/steps")}

  def handle_event("select", %{"repo" => name}, socket),
    do: {:noreply, push_patch(socket, to: ~p"/steps?#{[repo: name]}")}

  def handle_event(_event, _params, %{assigns: %{work: %{allowed?: false}}} = socket),
    do: {:noreply, put_flash(socket, :error, "Koba does not know you, so it changes nothing")}

  def handle_event("save", %{"number" => number, "text" => text} = params, socket) do
    number = String.to_integer(number)

    case Steps.save(socket.assigns.repository, number, text, params["skipped"] == "true") do
      :ok -> {:noreply, socket |> load() |> put_flash(:info, "Step #{number} is saved")}
      {:error, message} -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("reset", %{"number" => number}, socket) do
    :ok = Steps.reset(socket.assigns.repository, String.to_integer(number))
    {:noreply, load(socket)}
  end

  defp load(socket), do: assign(socket, steps: Steps.list(socket.assigns.repository))

  defp from(:koba), do: "text of Koba"
  defp from(:all), do: "yours, for all repositories"
  defp from(:repository), do: "yours, for this repository"

  defp own?(:repository, _), do: true
  defp own?(:all, ""), do: true
  defp own?(_, _), do: false

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">Instructions of the steps</h1>
        <p class="text-sm text-muted-foreground">
          An agent gets this text when it starts, and again when you send it to a step.
        </p>
      </div>

      <form id="steps-repository" phx-change="select" class="max-w-md space-y-1 text-sm">
        <label for="steps-select" class="font-medium">Applies to</label>
        <select
          id="steps-select"
          name="repo"
          class="h-9 w-full rounded-md border border-input bg-background px-3 text-sm"
        >
          <option value="">All repositories</option>
          <option :for={name <- @names} value={name} selected={name == @repository}>{name}</option>
        </select>
      </form>

      <.card>
        <.card_content class="divide-y p-6">
          <details
            :for={step <- @steps}
            id={"step-#{slug(@repository)}-#{step.number}"}
            phx-mounted={JS.ignore_attributes("open")}
            class="py-3 first:pt-0 last:pb-0"
          >
            <summary class="cursor-pointer">
              <span class={["font-medium", step.skipped && "text-muted-foreground line-through"]}>
                {step.number}. {step.name}
              </span>
              <span class="ml-2 text-xs text-muted-foreground">
                {from(step.from)}{if step.skipped, do: ", agents skip it"}
              </span>
              <span class="mt-1 block text-sm text-muted-foreground">{step.instructions}</span>
            </summary>
            <form phx-submit="save" class="mt-3 space-y-3">
              <input type="hidden" name="number" value={step.number} />
              <.textarea
                id={"text-#{slug(@repository)}-#{step.number}"}
                name="text"
                value={step.instructions}
                rows="4"
                aria-label={"Instructions of step #{step.number}"}
              />
              <label class="flex items-center gap-2 text-sm">
                <input type="checkbox" name="skipped" value="true" checked={step.skipped} />
                Agents skip this step
              </label>
              <div class="flex gap-2">
                <.button type="submit" size="sm">Save</.button>
                <.button
                  :if={own?(step.from, @repository)}
                  type="button"
                  variant="ghost"
                  size="sm"
                  phx-click="reset"
                  phx-value-number={step.number}
                >
                  Remove my text
                </.button>
              </div>
            </form>
          </details>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
