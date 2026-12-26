defmodule KobaWeb.PlanLive do
  @moduledoc "The planner for all repositories, or for a selection. See `docs/specs/k25-plan-page.md`."
  use KobaWeb, :live_view

  import KobaWeb.PlanComponents, only: [planner: 1, targets: 1]

  alias Koba.{Board, Observer, Planner, Pulls, Workspace}

  # A selection has the limit of `Planner.plans/1`.
  @limit 20

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Planner.subscribe()
      # The button that starts an agent needs the tickets.
      Observer.subscribe()
      Workspace.subscribe()
      Pulls.subscribe()
    end

    {:ok, assign(socket, page_title: "Plan", texts: %{}, parts: %{})}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    only = params |> Map.get("repos", "") |> String.split(",", trim: true) |> Enum.uniq()
    {:noreply, socket |> assign(only: only) |> load() |> plans()}
  end

  @impl true
  def handle_info(event, socket) when event in [:observed, :workspace_observed, :pulls_observed],
    do: {:noreply, load(socket)}

  def handle_info(:plans_changed, socket), do: {:noreply, plans(socket)}

  @impl true
  def handle_event("plan-" <> _, _params, %{assigns: %{work: %{allowed?: false}}} = socket),
    do: {:noreply, put_flash(socket, :error, "Koba does not know you, so it changes nothing")}

  def handle_event("plan-text", %{"record" => id} = params, socket),
    do: {:noreply, keep(socket, id, params)}

  def handle_event("plan-start", %{"text" => text} = params, socket) do
    socket = keep(socket, "new", params)

    if params["repository"] in socket.assigns.repositories,
      do: {:noreply, sent(socket, "new", Planner.start(params["repository"], text))},
      else: {:noreply, put_flash(socket, :error, "Select the repository first")}
  end

  def handle_event("plan-revise", %{"record" => id, "text" => text}, socket),
    do: {:noreply, sent(socket, id, Planner.revise(id, text))}

  def handle_event("plan-again", %{"id" => id}, socket) do
    case Planner.again(id) do
      {:ok, _plan} -> {:noreply, socket}
      {:error, message} -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  # Koba keeps each change at once, so a new read of the page loses no text.
  def handle_event("plan-edit", %{"record" => id} = params, socket) do
    edit(socket, id, params)
    {:noreply, socket}
  end

  def handle_event("plan-add", %{"record" => id, "status" => status} = params, socket) do
    case edit(socket, id, params) do
      :ok ->
        later(fn -> Planner.create(Planner.item(id), params["target"], status) end)
        {:noreply, socket}

      {:error, message} ->
        {:noreply, put_flash(socket, :error, message)}
    end
  end

  # The enter key in a text gives no button, so it adds nothing.
  def handle_event("plan-add", _params, socket), do: {:noreply, socket}

  def handle_event("plan-todo", %{"id" => id}, socket) do
    later(fn -> Planner.todo(Planner.item(id)) end)
    {:noreply, socket}
  end

  def handle_event("plan-drop", %{"id" => id}, socket) do
    case Planner.drop(Planner.item(id)) do
      :ok -> {:noreply, socket}
      {:error, message} -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("plan-close", %{"id" => id}, socket) do
    :ok = Planner.close(id)
    {:noreply, socket}
  end

  defp edit(socket, id, params) do
    item = Planner.item(id)
    plan = Enum.find(socket.assigns.plans, &(&1.id == item.plan_id))
    Planner.edit(item, params, (plan && socket.assigns.parts[plan.repository]) || [])
  end

  # A tracker can be slow. The item shows the result, also when the page is closed.
  defp later(work), do: Task.Supervisor.start_child(Koba.Work.Programs, work)

  # The form for a change of the drafts has no repository.
  defp keep(socket, id, params) do
    texts = Map.put(socket.assigns.texts, id, params["text"])
    repository = params["repository"] || texts["repository"]
    assign(socket, texts: Map.put(texts, "repository", repository))
  end

  defp sent(socket, id, {:ok, _plan}),
    do: assign(socket, texts: Map.delete(socket.assigns.texts, id))

  defp sent(socket, _id, {:error, message}), do: put_flash(socket, :error, message)

  defp plans(socket) do
    plans =
      case socket.assigns.only do
        [] -> Planner.plans([], @limit)
        only -> Planner.plans(only)
      end

    # Each key press comes here, so the page reads the files of a repository only one time.
    parts =
      for %{repository: name} <- plans, reduce: socket.assigns.parts do
        parts -> Map.put_new_lazy(parts, name, fn -> Planner.parts(name) end)
      end

    assign(socket, plans: plans, parts: parts, targets: targets(plans))
  end

  defp load(socket) do
    only = socket.assigns.only
    repositories = Enum.filter(Planner.repositories(), &Board.selected?(&1, only))

    assign(socket,
      repositories: repositories,
      missing: Enum.reject(only, &(repositories != [] and Board.selected?(&1, repositories))),
      tickets: Board.report(only).tickets,
      config_error: Workspace.config_error()
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div>
        <h1 class="text-2xl font-semibold tracking-tight break-words">
          {if @only == [], do: "Plan", else: "Plan for #{Enum.join(@only, ", ")}"}
        </h1>
        <.link
          :if={@only != []}
          id="all-repositories"
          patch={plan_path([])}
          class="text-sm underline underline-offset-4"
        >
          All repositories
        </.link>
      </div>

      <.config_notice error={@config_error} />

      <.planner
        repositories={@repositories}
        missing={@missing}
        many?={length(@only) != 1}
        plans={@plans}
        targets={@targets}
        parts={@parts}
        texts={@texts}
        tickets={@tickets}
        work={@work}
      />
    </Layouts.app>
    """
  end
end
