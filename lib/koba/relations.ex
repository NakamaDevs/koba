defmodule Koba.Relations do
  @moduledoc """
  The repositories that work together, in groups, with a place for each on a map.

  A relation is a submodule, a line in the file, or a shared Linear project.
  """

  alias Koba.Config

  @row 64

  @doc "`rows` come from `Koba.Workspace.report/0`. The largest group from the file is first."
  def groups(rows, config) do
    edges = edges(rows, config)

    edges
    |> Enum.flat_map(&[&1.from, &1.to])
    |> Enum.uniq()
    |> components(edges)
    |> Enum.map(&place(&1, edges))
    |> Enum.sort_by(fn %{nodes: nodes} ->
      # The repositories of the file come before clones of other people.
      {not Enum.any?(nodes, &Config.find(config, &1.name)), -length(nodes), hd(nodes).name}
    end)
  end

  defp edges(rows, config) do
    by_path = Map.new(rows, &{&1.path, &1})

    submodules =
      for %{submodule?: true, repository: name} = row when name != nil <- rows,
          parent = by_path[row.parent],
          parent.repository,
          do: edge(parent.repository, name, :submodule, row.path)

    related =
      for entry <- config["repositories"], other <- entry["related"] do
        edge(entry["repository"], other["repository"], :related, other["why"])
      end

    owners =
      for entry <- config["repositories"], project <- entry["linear_projects"] do
        {project, entry["repository"]}
      end

    projects =
      for {{_id, name}, [first | others]} <-
            Enum.group_by(owners, fn {p, _} -> {p["id"], p["name"]} end, &elem(&1, 1)),
          other <- others,
          do: edge(first, other, :project, name)

    all = related ++ submodules ++ projects
    spelling = all |> Enum.flat_map(&[&1.from, &1.to]) |> names(config)

    all
    |> Enum.map(&%{&1 | from: spelling[key(&1.from)], to: spelling[key(&1.to)]})
    |> Enum.uniq_by(&{&1.from, &1.to, &1.kind})
    |> Enum.reject(&(&1.from == &1.to))
  end

  defp edge(from, to, kind, why), do: %{from: from, to: to, kind: kind, why: why}

  # One spelling for each name. The file wins.
  defp names(found, config) do
    (found ++ Enum.map(config["repositories"], & &1["repository"])) |> Map.new(&{key(&1), &1})
  end

  defp key(name), do: String.downcase(name)

  defp components([], _edges), do: []

  defp components([name | _] = names, edges) do
    group = reach([name], [], edges)
    [group | components(names -- group, edges)]
  end

  defp reach([], seen, _edges), do: Enum.reverse(seen)

  defp reach([name | rest], seen, edges) do
    if name in seen,
      do: reach(rest, seen, edges),
      else: reach(rest ++ neighbours(name, edges), [name | seen], edges)
  end

  defp neighbours(name, edges) do
    for edge <- edges, name in [edge.from, edge.to] do
      if edge.from == name, do: edge.to, else: edge.from
    end
  end

  # The busiest repository is in the center, and the others are left and right of
  # it. Two columns keep long names apart.
  defp place(names, edges) do
    center =
      Enum.max_by(
        names,
        &{length(neighbours(&1, edges)), -Enum.find_index(names, fn n -> n == &1 end)}
      )

    others = tl(reach([center], [], edges))
    rows = max(1, ceil(length(others) / 2))
    height = rows * @row + 16
    left = ceil(length(others) / 2)
    {left, right} = Enum.split(others, left)

    nodes =
      [%{name: center, x: 500, y: height / 2}] ++
        column(left, 140, height) ++ column(right, 860, height)

    %{
      nodes: nodes,
      edges: Enum.filter(edges, &(&1.from in names)),
      height: height
    }
  end

  defp column(names, x, height) do
    step = height / max(1, length(names))
    for {name, index} <- Enum.with_index(names), do: %{name: name, x: x, y: step * (index + 0.5)}
  end
end
