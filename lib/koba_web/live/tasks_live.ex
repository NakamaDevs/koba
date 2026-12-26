defmodule KobaWeb.TasksLive do
  @moduledoc "All tasks that Koba does at fixed times."
  use KobaWeb, :live_view

  alias Koba.{Tasks, Workspace}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Tasks.subscribe()
      Workspace.subscribe()
    end

    {:ok, socket |> assign(page_title: "Tasks") |> load()}
  end

  @impl true
  def handle_event("run", %{"id" => id}, socket) do
    socket =
      with %{} = task <- Tasks.find(id), {:error, message} <- Tasks.start(task) do
        put_flash(socket, :error, message)
      else
        nil -> put_flash(socket, :error, "This task is no longer in koba.json")
        {:ok, :started} -> clear_flash(socket)
        {:ok, :queued} -> put_flash(socket, :info, "#{Tasks.find(id)["name"]} waits for its turn")
      end

    {:noreply, load(socket)}
  end

  def handle_event("unqueue", %{"number" => number}, socket) do
    Tasks.remove(String.to_integer(number))
    {:noreply, load(socket)}
  end

  def handle_event("dismiss", %{"id" => id}, socket) do
    Tasks.Watch.dismiss(id)
    {:noreply, load(socket)}
  end

  @impl true
  def handle_info({:task_changed, _}, socket),
    do: {:noreply, KobaWeb.Refresh.soon(socket, &load/1)}

  def handle_info(:refresh, socket), do: {:noreply, KobaWeb.Refresh.due(socket, &load/1)}
  def handle_info(:workspace_observed, socket), do: {:noreply, load(socket)}

  defp load(socket) do
    {reads, reviews} = Enum.split_with(Tasks.overview(), &Tasks.read?(&1.task))

    assign(socket,
      reads: reads,
      reviews: reviews,
      alerts: Tasks.Watch.open_alerts(),
      config_error: Workspace.config_error(),
      queue: Tasks.queue(),
      lanes: Tasks.Lanes.status()
    )
  end

  # The step that is open now, with its place.
  defp now_at(row) do
    steps = if row.run.state == "running", do: Tasks.progress(row.task, row.run), else: []

    case Enum.find_index(steps, &(&1.state in ["running", "waiting"])) do
      nil ->
        nil

      index ->
        "Step #{index + 1} of #{length(steps)}: #{Enum.at(steps, index).name}"
    end
  end

  defp next_text(%{paused?: true}), do: "Paused"
  defp next_text(%{next: nil}), do: "Soon"
  defp next_text(row), do: local_time(row.next)

  attr :id, :string, required: true
  attr :rows, :list, required: true

  defp task_table(assigns) do
    ~H"""
    <.table id={@id}>
      <.table_header>
        <.table_row>
          <.table_head>Task</.table_head>
          <.table_head>Schedule</.table_head>
          <.table_head>Next time</.table_head>
          <.table_head>Last run</.table_head>
          <.table_head><span class="sr-only">Start</span></.table_head>
        </.table_row>
      </.table_header>
      <.table_body>
        <.table_row :for={row <- @rows} id={"task-" <> row.task["id"]}>
          <.table_cell class="min-w-56">
            <.link
              navigate={~p"/tasks/#{row.task["id"]}"}
              class="font-medium underline-offset-4 hover:underline"
            >
              {row.task["name"]}
            </.link>
            <p class="text-xs text-muted-foreground">{Tasks.about(row.task)}</p>
          </.table_cell>
          <.table_cell class="whitespace-nowrap">{Tasks.schedule_text(row.task)}</.table_cell>
          <.table_cell class="whitespace-nowrap" data-column="next">
            {next_text(row)}
          </.table_cell>
          <.table_cell data-column="last">
            <%= if row.run do %>
              <.task_state state={row.run.state} />
              <p class="text-xs text-muted-foreground">
                {now_at(row) || local_time(row.run.started_at)}
              </p>
            <% else %>
              <span class="whitespace-nowrap text-muted-foreground">No run yet</span>
            <% end %>
          </.table_cell>
          <.table_cell class="text-right">
            <.button
              id={"run-" <> row.task["id"]}
              size="sm"
              variant="outline"
              phx-click="run"
              phx-value-id={row.task["id"]}
              disabled={row.run != nil and row.run.state == "running"}
              aria-label={"Run now: " <> row.task["name"]}
            >
              <.lucide name="lucide-play" class="mr-1.5 size-3.5" /> Run now
            </.button>
          </.table_cell>
        </.table_row>
      </.table_body>
    </.table>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">Tasks</h1>
        <p class="text-sm text-muted-foreground">
          What Koba does at fixed times. Open a task to see its workflow. The times are those
          of the computer that runs Koba.
        </p>
        <.link
          id="repository-tasks"
          navigate={~p"/repository-tasks"}
          class="mt-2 inline-flex items-center gap-1.5 text-sm font-medium underline-offset-4 hover:underline"
        >
          <.lucide name="lucide-code" class="size-4" /> See every task of every repository
        </.link>
      </div>

      <.config_notice error={@config_error} />
      <.task_alerts alerts={@alerts} />
      <.task_queue queue={@queue} lanes={@lanes} />

      <.card>
        <.card_header>
          <.card_title class="text-lg">Project reviews</.card_title>
          <.card_description>
            Daily and weekly work from <code>tasks</code> in <code>koba.json</code>.
          </.card_description>
        </.card_header>
        <.card_content>
          <.task_table :if={@reviews != []} id="reviews" rows={@reviews} />
          <p :if={@reviews == []} id="no-reviews" class="text-sm text-muted-foreground">
            There is no review yet. Add one to <code>tasks</code> in <code>koba.json</code>.
          </p>
        </.card_content>
      </.card>

      <.card>
        <.card_header>
          <.card_title class="text-lg">Regular reads</.card_title>
          <.card_description>Koba's own work, which keeps the other pages current.</.card_description>
        </.card_header>
        <.card_content><.task_table id="reads" rows={@reads} /></.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
