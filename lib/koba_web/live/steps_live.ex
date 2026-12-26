defmodule KobaWeb.StepsLive do
  @moduledoc """
  What an agent does in each step, for all repositories or for one, and the files of the
  repository that add to it.
  """
  use KobaWeb, :live_view

  alias Koba.{Instructions, Observer, Work.Steps}

  @impl true
  def mount(_params, _session, socket) do
    names = Observer.names() |> Enum.sort_by(&String.downcase/1)
    {:ok, assign(socket, page_title: "Steps", names: names)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    repository = if params["repo"] in socket.assigns.names, do: params["repo"], else: ""
    {:noreply, socket |> assign(repository: repository) |> load()}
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

  defp load(%{assigns: %{repository: ""}} = socket),
    do: assign(socket, steps: Steps.list(), rules: nil, error: nil, note: nil)

  defp load(%{assigns: %{repository: repository}} = socket) do
    case Instructions.read(repository) do
      {:ok, %{parent: parent, children: children, note: note} = instructions} ->
        steps = Steps.list(repository, List.wrap(parent) ++ children)
        rules = if note, do: nil, else: Instructions.rules(instructions)
        assign(socket, steps: steps, rules: rules, error: nil, note: note)

      {:error, message} ->
        assign(socket, steps: Steps.list(repository), rules: nil, error: message, note: nil)
    end
  end

  defp from(:koba), do: "text of Koba"
  defp from(:all), do: "yours, for all repositories, only in Koba"
  defp from(:repository), do: "yours, for this repository, only in Koba"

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
        <p :if={@repository != ""} class="mt-1 text-sm text-muted-foreground">
          The files in <code>.koba/steps</code>
          of the default branch add to it, and the later text wins. The file of a part applies only to
          this part. A form here changes only the text in Koba. To change a file, push it and fetch it.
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

      <p
        :if={@error}
        id="steps-error"
        role="alert"
        class="rounded-md border border-destructive/50 p-3 text-sm text-destructive"
      >
        {@error} No agent and no plan starts in this repository before this is correct. The files are not on this page now.
      </p>
      <p :if={@note} id="steps-note" class="text-sm text-muted-foreground">
        {@note}, so this page cannot show its files.
      </p>

      <.card :if={@rules} id="planner-rules">
        <.card_header>
          <.card_title class="text-lg">Rules for a spec and a plan</.card_title>
          <.card_description>
            "Plan new work" uses <code>.koba/spec.md</code>
            and <code>.koba/plan.md</code>
            of the repository and of its parts. They add to the rules of Koba, and the later text wins.
          </.card_description>
        </.card_header>
        <.card_content class="space-y-4">
          <p :if={@rules == []} class="text-sm text-muted-foreground">
            This repository has no such file.
          </p>
          <div :for={file <- @rules} data-file={file.path} class="border-l-2 pl-3 text-sm">
            <code class="text-xs break-all">{file.path}</code>
            <span :if={file.part != ""} class="text-xs text-muted-foreground">
              only for {file.part}
            </span>
            <p class="break-words whitespace-pre-line text-muted-foreground">{file.text}</p>
          </div>
        </.card_content>
      </.card>

      <.card>
        <.card_content class="divide-y p-6">
          <details
            :for={step <- @steps}
            id={"step-#{slug(@repository)}-#{step.number}"}
            phx-mounted={JS.ignore_attributes("open")}
            class="py-3 first:pt-0 last:pb-0"
          >
            <summary class="cursor-pointer">
              <span
                data-skipped={step.skip?}
                class={["font-medium", step.skip? && "text-muted-foreground line-through"]}
              >
                {step.number}. {step.name}
              </span>
              <span class="ml-2 text-xs text-muted-foreground">
                {from(step.from)}{if step.skipped, do: ", agents skip it"}
              </span>
              <span data-base class="mt-1 block text-sm text-muted-foreground">
                {step.instructions}
              </span>
              <span
                :for={file <- step.files}
                data-file={file.path}
                class="mt-2 block border-l-2 pl-3 text-sm text-muted-foreground"
              >
                <code class="text-xs break-all text-foreground">{file.path}</code>
                <span :if={file.part != ""} class="text-xs">only for {file.part}</span>
                <span :if={file.program} data-program class="block">
                  Program: <code class="break-all text-foreground">{file.program}</code>
                </span>
                <span class="block break-words whitespace-pre-line">{file.text}</span>
              </span>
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
