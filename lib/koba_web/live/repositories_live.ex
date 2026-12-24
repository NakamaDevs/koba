defmodule KobaWeb.RepositoriesLive do
  use KobaWeb, :live_view

  alias Koba.Workspace

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Workspace.subscribe()
    {:ok, socket |> assign(page_title: "Repositories") |> load()}
  end

  @impl true
  def handle_info(:workspace_observed, socket), do: {:noreply, load(socket)}

  defp load(socket) do
    assign(socket,
      report: Workspace.report(),
      observed: String.downcase(Application.fetch_env!(:koba, :repository))
    )
  end

  # A folder and a repository that is only on GitHub can have the same name.
  defp id(%{path: nil, name: name}), do: "github-" <> name
  defp id(%{path: "."}), do: "repository-root"
  defp id(%{path: path}), do: "repository-" <> String.replace(path, ~r/[^\w-]/, "-")

  defp observed?(row, observed), do: row.repository && String.downcase(row.repository) == observed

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
    <Layouts.app flash={@flash}>
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">Repositories</h1>
        <p class="text-sm text-muted-foreground">
          Last read of the disk: {read_time(@report.local_read_at)}. Last good read of GitHub: {read_time(
            @report.github_read_at
          )}.
        </p>
      </div>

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
          label="Open issues"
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
          <.card_title class="text-lg">Most active first</.card_title>
          <.card_description>
            A child repository is below its parent. The counts are GitHub issues: issues in
            Linear are not here. Each activity chart has its own scale.
          </.card_description>
        </.card_header>
        <.card_content class="overflow-x-auto">
          <.table class="[&_th]:px-3 [&_td]:px-3">
            <.table_header>
              <.table_row>
                <.table_head>Repository</.table_head>
                <.table_head>Activity, 30 days</.table_head>
                <.table_head class="text-right">Commits</.table_head>
                <.table_head class="text-right">Issues</.table_head>
                <.table_head class="text-right whitespace-nowrap">Pull requests</.table_head>
                <.table_head class="text-right">Worktrees</.table_head>
                <.table_head class="whitespace-nowrap">Last activity</.table_head>
              </.table_row>
            </.table_header>
            <.table_body>
              <.table_row :for={row <- @report.repositories} id={id(row)}>
                <.table_cell class="py-3">
                  <div
                    class="flex items-center gap-2 whitespace-nowrap"
                    style={"padding-left: #{row.depth * 1.25}rem"}
                  >
                    <.lucide
                      name={if row.depth == 0, do: "lucide-folder-tree", else: "lucide-folder-git-2"}
                      class="text-muted-foreground"
                    />
                    <a :if={row.url} href={row.url} class="font-medium hover:underline">{row.name}</a>
                    <span :if={!row.url} class="font-medium" title={row.repository}>{row.name}</span>
                    <.badge :if={row.submodule?} variant="outline">submodule</.badge>
                    <.badge :if={row.meta?} variant="outline">meta</.badge>
                    <.badge :if={!row.local?} variant="outline">GitHub only</.badge>
                    <.badge :if={row.archived?} variant="outline">archived</.badge>
                  </div>
                </.table_cell>
                <.table_cell class="py-3"><.activity row={row} /></.table_cell>
                <.table_cell data-column="commits" class="py-3 text-right tabular-nums">
                  {row.commits}
                </.table_cell>
                <.table_cell data-column="issues" class="py-3 text-right tabular-nums">
                  <.link
                    :if={observed?(row, @observed)}
                    navigate={~p"/"}
                    class="font-medium underline underline-offset-4"
                  >{row.issues || "–"}</.link>
                  <span :if={!observed?(row, @observed)}>{row.issues || "–"}</span>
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
    </Layouts.app>
    """
  end
end
