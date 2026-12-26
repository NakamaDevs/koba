defmodule KobaWeb.MapLive do
  @moduledoc "The repositories that work together."
  use KobaWeb, :live_view

  alias Koba.{Config, Observer, Relations, Workspace}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Observer.subscribe()
      Workspace.subscribe()
    end

    {:ok, socket |> assign(page_title: "Map") |> load()}
  end

  @impl true
  def handle_info(event, socket) when event in [:observed, :workspace_observed],
    do: {:noreply, load(socket)}

  defp load(socket) do
    report = Workspace.report()

    assign(socket,
      report: report,
      groups: Relations.groups(report.repositories, report.config),
      counts: Observer.counts()
    )
  end

  defp open(counts, name) do
    case counts[String.downcase(name)] do
      nil -> nil
      count -> count.github + count.linear
    end
  end

  defp short(name), do: name |> String.split("/") |> List.last()

  # An SVG text does not wrap or cut itself.
  defp cut(text),
    do: if(String.length(text) > 27, do: String.slice(text, 0, 26) <> "…", else: text)

  # A line between two boxes of one column goes around the boxes in that column. A
  # line from the left to the right goes above or below the box in the center.
  defp line(group, edge) do
    from = Enum.find(group.nodes, &(&1.name == edge.from))
    to = Enum.find(group.nodes, &(&1.name == edge.to))

    cond do
      from.x == to.x ->
        side = if from.x < 500, do: 115, else: -115
        bend = from.x + side + if(side > 0, do: 70, else: -70)

        "M #{from.x + side} #{from.y} C #{bend} #{from.y}, #{bend} #{to.y}, #{to.x + side} #{to.y}"

      500 in [from.x, to.x] ->
        "M #{from.x} #{from.y} L #{to.x} #{to.y}"

      true ->
        y = if from.y + to.y <= group.height, do: -10, else: group.height + 10
        "M #{from.x} #{from.y} C 340 #{y}, 660 #{y}, #{to.x} #{to.y}"
    end
  end

  defp kind_text(:related), do: "works with"
  defp kind_text(:submodule), do: "has the submodule"
  defp kind_text(:project), do: "shares a Linear project with"

  defp dash(:related), do: nil
  defp dash(:submodule), do: "8 5"
  defp dash(:project), do: "2 5"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} work={@work}>
      <div>
        <h1 class="text-2xl font-semibold tracking-tight">Map</h1>
        <p class="text-sm text-muted-foreground">
          Repositories that work together. The relations come from <code>koba.json</code>
          and from the submodules in Git. A repository with no relation is not here.
        </p>
      </div>

      <.config_notice error={@report.config_error} />

      <ul id="legend" class="flex flex-wrap gap-x-6 gap-y-2 text-sm">
        <li
          :for={
            {kind, text} <- [
              related: "Works with",
              submodule: "Submodule",
              project: "Same Linear project"
            ]
          }
          class="flex items-center gap-2"
        >
          <svg viewBox="0 0 40 4" class="h-1 w-10" aria-hidden="true">
            <path
              d="M 0 2 L 40 2"
              class="stroke-foreground"
              stroke-width="2"
              stroke-dasharray={dash(kind)}
            />
          </svg>
          {text}
        </li>
      </ul>

      <.alert :if={@groups == []} id="no-relations">
        <.lucide name="lucide-info" />
        <.alert_title>There is no relation yet</.alert_title>
        <.alert_description>
          Run <code>mix koba.setup</code>, or add <code>related</code>
          to a repository in <code>koba.json</code>.
        </.alert_description>
      </.alert>

      <.card :for={group <- @groups} id={"group-" <> slug(hd(group.nodes).name)}>
        <.card_header>
          <.card_title class="text-lg">
            {short(hd(group.nodes).name)}
            <span class="font-normal text-muted-foreground">
              and {plural(length(group.nodes) - 1, "repository", "repositories")}
            </span>
          </.card_title>
        </.card_header>
        <.card_content class="space-y-4">
          <div class="overflow-x-auto">
            <svg
              viewBox={"0 0 1000 #{group.height}"}
              class="w-full min-w-3xl"
              role="group"
              aria-label={"Map of #{short(hd(group.nodes).name)}. The list below has the same relations."}
            >
              <path
                :for={edge <- group.edges}
                d={line(group, edge)}
                fill="none"
                class="stroke-muted-foreground"
                stroke-width="1.5"
                stroke-dasharray={dash(edge.kind)}
              >
                <title>{short(edge.from)} {kind_text(edge.kind)} {short(edge.to)}: {edge.why}</title>
              </path>
              <.link
                :for={node <- group.nodes}
                navigate={tickets_path([node.name])}
                data-node={node.name}
                class="group outline-hidden"
              >
                <title>{node.name}</title>
                <rect
                  x={node.x - 115}
                  y={node.y - 24}
                  width="230"
                  height="48"
                  rx="8"
                  class="fill-card stroke-border group-hover:fill-accent group-focus-visible:stroke-ring"
                  stroke-width="1.5"
                />
                <text
                  x={node.x}
                  y={node.y - 3}
                  text-anchor="middle"
                  class="fill-foreground text-[14px] font-medium"
                >
                  {cut(short(node.name))}
                </text>
                <text
                  x={node.x}
                  y={node.y + 15}
                  text-anchor="middle"
                  class="fill-muted-foreground text-[12px]"
                >
                  {if count = open(@counts, node.name),
                    do: plural(count, "open ticket"),
                    else: "no tickets in Koba"}
                </text>
              </.link>
            </svg>
          </div>
          <details>
            <summary class="cursor-pointer text-sm font-medium">
              {plural(length(group.edges), "relation")}
            </summary>
            <ul class="mt-2 divide-y text-sm">
              <li :for={edge <- group.edges} data-relation={edge.kind} class="py-2">
                <span class="font-medium">{short(edge.from)}</span>
                {kind_text(edge.kind)}
                <span class="font-medium">{short(edge.to)}</span><span
                  :if={edge.why}
                  class="text-muted-foreground"
                >: {edge.why}</span>
              </li>
            </ul>
          </details>
          <ul
            :if={Enum.any?(group.nodes, &(Config.linear_projects(@report.config, &1.name) != []))}
            class="flex flex-wrap gap-x-6 gap-y-1 text-sm"
          >
            <li
              :for={node <- group.nodes}
              :if={Config.linear_projects(@report.config, node.name) != []}
            >
              <span class="font-medium">{short(node.name)}</span>
              <span class="text-muted-foreground">
                in Linear: {project_names(Config.linear_projects(@report.config, node.name))}
              </span>
            </li>
          </ul>
        </.card_content>
      </.card>
    </Layouts.app>
    """
  end
end
