defmodule KobaWeb.RepositoriesLive do
  use KobaWeb, :live_view

  alias Koba.{Observer, Workspace}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Workspace.subscribe()
      Observer.subscribe()
    end

    {:ok, socket |> assign(page_title: "Repositories", selected: []) |> load()}
  end

  @impl true
  def handle_info(event, socket) when event in [:workspace_observed, :observed],
    do: {:noreply, load(socket)}

  @impl true
  def handle_event("select", %{"repository" => name}, socket) do
    selected = socket.assigns.selected
    selected = if name in selected, do: List.delete(selected, name), else: selected ++ [name]
    {:noreply, assign(socket, selected: selected)}
  end

  defp load(socket), do: assign(socket, report: Workspace.report(), counts: Observer.counts())

  defp linear_count(_counts, %{linear_projects: []}), do: nil

  defp linear_count(counts, row) do
    case counts[String.downcase(row.repository)] do
      nil -> nil
      count -> count.linear
    end
  end

  # A folder and a repository that is only on GitHub can have the same name.
  defp id(%{path: nil, name: name}), do: "github-" <> name
  defp id(%{path: "."}), do: "repository-root"
  defp id(%{path: path}), do: "repository-" <> String.replace(path, ~r/[^\w-]/, "-")

  defp date(nil), do: "none"
  defp date(time), do: Calendar.strftime(time, "%Y-%m-%d")

  attr :id, :string, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :value, :integer, required: true

  defp total(assigns) do
    ~H"""
    <.card id={@id}>
      <.card_content class="p-4">
        <p class="flex items-center gap-2 text-sm text-muted-foreground">
          <.lucide name={@icon} /> {@label}
        </p>
        <p class="mt-1 text-2xl font-semibold tracking-tight">{@value}</p>
      </.card_content>
    </.card>
    """
  end

  attr :row, :map, required: true

  # Each chart has its own scale: one busy repository would flatten all others.
  defp activity(assigns) do
    days = assigns.row.days
    top = days |> Enum.map(&elem(&1, 1)) |> Enum.max()
    assigns = assign(assigns, bars: Enum.with_index(days), top: top)

    ~H"""
    <svg
      :if={@top > 0}
      viewBox="0 0 120 24"
      class="h-6 w-30"
      role="img"
      aria-label={"Commits on each of the last 30 days in #{@row.name}. The highest day has #{@top}."}
    >
      <g :for={{{day, count}, index} <- @bars}>
        <rect
          :if={count > 0}
          x={index * 4}
          y={24 - max(2, 24 * count / @top)}
          width="3"
          height={max(2, 24 * count / @top)}
          rx="1"
          class="fill-chart-2"
        />
        <rect x={index * 4} y="0" width="4" height="24" fill="transparent">
          <title>{day}: {plural(count, "commit")}</title>
        </rect>
      </g>
    </svg>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">Repositories</h1>
        <p class="text-sm text-muted-foreground">
          Last read of the disk: {read_time(@report.local_read_at)}. Last good read of GitHub: {read_time(
            @report.github_read_at
          )}.
        </p>
      </div>

      <.config_notice error={@report.config_error} />

      <.alert :if={@report.local_read_at == nil} id="first-read">
        <.lucide name="lucide-loader" />
        <.alert_title>Koba reads your repositories for the first time</.alert_title>
        <.alert_description>
          This takes about a minute. The page shows them when they are ready.
        </.alert_description>
      </.alert>

      <div class="grid grid-cols-2 gap-4 lg:grid-cols-5">
        <.total
          id="total-repositories"
          icon="lucide-folder-git-2"
          label="Repositories"
          value={@report.totals.repositories}
        />
        <.total
          id="total-active"
          icon="lucide-activity"
          label="Active, 30 days"
          value={@report.totals.active}
        />
        <.total
          id="total-commits"
          icon="lucide-git-commit-horizontal"
          label="Commits, 30 days"
          value={@report.totals.commits}
        />
        <.total
          id="total-issues"
          icon="lucide-circle-dot"
          label="GitHub issues"
          value={@report.totals.issues}
        />
        <.total
          id="total-pulls"
          icon="lucide-git-pull-request"
          label="Open pull requests"
          value={@report.totals.pulls}
        />
      </div>

      <.card>
        <.card_header>
          <div class="flex min-h-9 items-center justify-between gap-4">
            <.card_title class="text-lg">Most active first</.card_title>
            <.link
              :if={@selected != []}
              id="open-selection"
              navigate={tickets_path(@selected)}
              class={button_variant(%{size: "sm"})}
            >
              Tickets of {plural(length(@selected), "repository", "repositories")}
            </.link>
          </div>
          <.card_description>
            Select a name to see its tickets in Koba, or right-click it for all options. A child
            repository is below its parent. Each activity chart has its own scale.
          </.card_description>
        </.card_header>
        <.card_content class="overflow-x-auto">
          <.table class="[&_th]:px-2 [&_td]:px-2">
            <.table_header>
              <.table_row>
                <.table_head>Repository</.table_head>
                <.table_head>Activity, 30 days</.table_head>
                <.table_head class="text-right">Commits</.table_head>
                <.table_head class="text-right">GitHub</.table_head>
                <.table_head class="text-right">Linear</.table_head>
                <.table_head class="text-right whitespace-nowrap">Pull requests</.table_head>
                <.table_head class="text-right">Worktrees</.table_head>
                <.table_head class="whitespace-nowrap">Last activity</.table_head>
              </.table_row>
            </.table_header>
            <.table_body id="repository-rows" phx-hook="RepositoryMenu">
              <.table_row :for={row <- @report.repositories} id={id(row)}>
                <.table_cell class="py-3">
                  <div
                    class="flex items-center gap-2 whitespace-nowrap"
                    style={"padding-left: #{row.depth * 1.25}rem"}
                  >
                    <.checkbox
                      :if={row.repository}
                      value={row.repository in @selected}
                      phx-click="select"
                      phx-value-repository={row.repository}
                      aria-label={"Select #{row.name}"}
                    />
                    <.lucide
                      name={if row.depth == 0, do: "lucide-folder-tree", else: "lucide-folder-git-2"}
                      class="text-muted-foreground"
                    />
                    <.link
                      :if={row.repository}
                      navigate={tickets_path([row.repository])}
                      class="font-medium hover:underline"
                      data-koba={tickets_path([row.repository])}
                      data-github={row.url}
                    >
                      {row.name}
                    </.link>
                    <span :if={!row.repository} class="font-medium">{row.name}</span>
                    <.link
                      :if={row.repository}
                      navigate={tickets_path([row.repository])}
                      class="text-muted-foreground hover:text-foreground"
                      aria-label={"Tickets of #{row.name} in Koba"}
                      title="Tickets in Koba"
                    >
                      <.lucide name="lucide-list-checks" />
                    </.link>
                    <a
                      :if={row.url}
                      href={row.url}
                      class="text-muted-foreground hover:text-foreground"
                      aria-label={"#{row.name} on GitHub"}
                      title="Open on GitHub"
                    >
                      <.lucide name="lucide-external-link" />
                    </a>
                    <.badge :if={row.submodule?} variant="outline">submodule</.badge>
                    <.badge :if={row.meta?} variant="outline">meta</.badge>
                    <.badge :if={length(row.linear_projects) > 1} variant="outline">
                      {length(row.linear_projects)} Linear projects
                    </.badge>
                    <.badge :if={!row.local?} variant="outline">GitHub only</.badge>
                    <.badge :if={row.archived?} variant="outline">archived</.badge>
                  </div>
                </.table_cell>
                <.table_cell class="py-3"><.activity row={row} /></.table_cell>
                <.table_cell data-column="commits" class="py-3 text-right tabular-nums">
                  {row.commits}
                </.table_cell>
                <.table_cell data-column="issues" class="py-3 text-right tabular-nums">
                  {row.issues || "–"}
                </.table_cell>
                <.table_cell
                  data-column="linear"
                  class="py-3 text-right tabular-nums"
                  title={project_names(row.linear_projects)}
                >
                  {linear_count(@counts, row) || "–"}
                </.table_cell>
                <.table_cell data-column="pulls" class="py-3 text-right tabular-nums">
                  {row.pulls || "–"}
                </.table_cell>
                <.table_cell data-column="worktrees" class="py-3 text-right tabular-nums">
                  {row.worktrees || "–"}
                </.table_cell>
                <.table_cell class="py-3 whitespace-nowrap text-muted-foreground">
                  {date(row.last_activity)}
                </.table_cell>
              </.table_row>
            </.table_body>
          </.table>
        </.card_content>
      </.card>

      <div
        id="repository-menu"
        popover="manual"
        phx-update="ignore"
        role="menu"
        class="fixed m-0 w-48 rounded-md border bg-popover p-1 text-sm text-popover-foreground shadow-md"
      >
        <a
          :for={
            {target, icon, text} <- [
              {"koba", "lucide-list-checks", "Tickets in Koba"},
              {"github", "lucide-external-link", "Open on GitHub"}
            ]
          }
          id={"repository-menu-" <> target}
          role="menuitem"
          class="flex items-center gap-2 rounded-sm px-2 py-1.5 hover:bg-accent focus:bg-accent focus:outline-hidden"
        >
          <.lucide name={icon} /> {text}
        </a>
      </div>
    </Layouts.app>
    """
  end
end
