defmodule KobaWeb.RepositoryTasksLive do
  @moduledoc "Every mise task of every repository, with its code. See K13."
  use KobaWeb, :live_view

  alias Koba.Tasks
  alias Koba.Tasks.Catalog

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Tasks.subscribe()
    {:ok, assign(socket, page_title: "Repository tasks", all: Catalog.all())}
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, socket |> assign(q: to_string(params["q"])) |> find()}

  @impl true
  def handle_event("search", %{"q" => text}, socket),
    do: {:noreply, push_patch(socket, to: ~p"/repository-tasks?#{[q: text]}", replace: true)}

  @impl true
  def handle_info({:task_changed, "read-tasks"}, socket),
    do: {:noreply, socket |> assign(all: Catalog.all()) |> find()}

  def handle_info({:task_changed, _}, socket), do: {:noreply, socket}

  defp find(%{assigns: %{all: all, q: text}} = socket) do
    rows = Catalog.search(all, text)

    assign(socket,
      form: to_form(%{"q" => text}),
      rows: rows,
      count: rows |> Enum.map(&length(&1.tasks)) |> Enum.sum(),
      ready: Enum.count(all, &checks?/1)
    )
  end

  defp checks?(row), do: Enum.any?(row.tasks, &(&1["name"] == "checks"))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div class="space-y-1">
        <.link
          navigate={~p"/tasks"}
          class="inline-flex items-center gap-1 text-sm text-muted-foreground hover:text-foreground"
        >
          <.lucide name="lucide-arrow-left" class="size-3.5" /> Tasks
        </.link>
        <h1 class="text-2xl font-semibold tracking-tight">Repository tasks</h1>
        <p class="max-w-2xl text-sm text-muted-foreground">
          Every <code>mise</code> task of every repository, with its code, as the default branch
          has it. A review runs the tasks that start with <code>checks:</code>.
        </p>
      </div>

      <.form for={@form} id="search" phx-change="search" phx-submit="search">
        <.input
          field={@form[:q]}
          type="text"
          placeholder="A repository, a task, or a part of the code"
          aria-label="Search"
          phx-debounce="200"
        />
      </.form>

      <p id="count" class="text-sm text-muted-foreground">
        {plural(@count, "task")} in {plural(length(@rows), "repository", "repositories")}. {@ready} of {length(
          @all
        )} define <code>checks</code>.
      </p>

      <.card :for={row <- @rows} id={"repository-" <> String.replace(row.repository, "/", "--")}>
        <details
          id={"open-" <> row.repository}
          open={@q != ""}
          phx-mounted={@q == "" && JS.ignore_attributes("open")}
        >
          <summary class="flex cursor-pointer flex-wrap items-center gap-x-3 gap-y-1 p-4 text-sm">
            <span class="font-medium">{row.repository}</span>
            <.badge :if={checks?(row)} variant="secondary">checks</.badge>
            <span class="text-muted-foreground">
              {if row.tasks == [], do: "No tasks", else: plural(length(row.tasks), "task")}<span :if={
                row.commit
              }>, commit {row.commit} of {row.committed_at}</span>
            </span>
          </summary>
          <div class="space-y-5 border-t p-4">
            <p :if={row.error} class="text-sm break-words">{row.error}</p>
            <div :for={task <- row.tasks} data-task={task["name"]} class="space-y-1">
              <p class="text-sm font-medium">{task["name"]}</p>
              <p class="text-xs text-muted-foreground">
                {task["description"]} <span class="font-mono">{task["source"]}</span>
                <span :if={task["depends"] != []}>
                  After: {Enum.join(task["depends"], ", ")}
                </span>
              </p>
              <pre
                :if={task["code"] != ""}
                class="max-h-96 overflow-auto rounded-lg border p-3 text-xs"
                phx-no-format
              >{task["code"]}</pre>
            </div>
          </div>
        </details>
      </.card>
    </Layouts.app>
    """
  end
end
