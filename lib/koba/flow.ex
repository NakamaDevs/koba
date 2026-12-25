defmodule Koba.Flow do
  @moduledoc """
  The stages from a merged pull request to production, and how far work is.
  See `docs/specs/k11-flow.md`.

  A stage is a map with text keys, because it goes to the database. Its kind is
  `shared` for a pattern such as `integration/*`, `branch` for a branch before the
  last one, `main` for the last branch, or `production` for a tag.
  """

  alias Koba.Config

  @order [:other, :shared, :branch, :main, :production]
  @kinds Map.new(@order, &{Atom.to_string(&1), &1})

  @type place :: %{kind: atom(), name: String.t(), index: integer(), last?: boolean()}

  @doc "The stages of a repository from the file, or only its default branch."
  def stages(config, repository, default \\ "main") do
    entry = Config.find(config, repository)

    flow = (entry && entry["flow"]) || config["flow"] || %{"branches" => [default]}
    {before, [main]} = Enum.split(flow["branches"], -1)

    Enum.map(before, &stage(&1, if(&1 =~ "*", do: "shared", else: "branch"))) ++
      [stage(main, "main")] ++
      if(flow["production_tag"], do: [stage(flow["production_tag"], "production")], else: [])
  end

  defp stage(name, kind), do: %{"name" => name, "kind" => kind}

  @doc """
  The farthest stage of each merged pull request, by number. `merged` has the stage
  that Git gives for a merge commit.
  """
  def places(pulls, stages, merged) do
    from = pulls |> Enum.reject(& &1["fork"]) |> Enum.group_by(& &1["branch"])
    own = Map.new(pulls, &{&1["number"], own(&1, stages, merged)})
    last = length(stages) - 1

    for pull <- pulls do
      {index, name} =
        pull |> reach(from, %{}) |> Map.keys() |> Enum.map(&own[&1]) |> Enum.max_by(&elem(&1, 0))

      kind = if index < 0, do: :other, else: @kinds[Enum.at(stages, index)["kind"]]
      # A branch that is no stage has its own name, not the name of another branch.
      name = if index < 0, do: pull["base"], else: name

      {pull["number"], %{kind: kind, name: name, index: index, last?: index == last}}
    end
  end

  # The later pull requests that took the target branch, or the same source branch.
  defp reach(pull, from, seen) do
    seen = Map.put(seen, pull["number"], true)
    branches = if pull["fork"], do: [pull["base"]], else: [pull["base"], pull["branch"]]

    for branch <- branches,
        next <- Map.get(from, branch, []),
        next["merged_at"] >= pull["merged_at"],
        reduce: seen do
      seen -> if seen[next["number"]], do: seen, else: reach(next, from, seen)
    end
  end

  defp own(pull, stages, merged) do
    by_name = Enum.find_index(stages, &on?(&1, pull["base"])) || -1
    by_git = Enum.find_index(stages, &(&1["name"] == merged[pull["merge_commit"]])) || -1

    if by_git > by_name,
      do: {by_git, Enum.at(stages, by_git)["name"]},
      else: {by_name, pull["base"]}
  end

  defp on?(%{"kind" => "production"}, _branch), do: false

  defp on?(%{"name" => name}, branch) do
    pattern = name |> Regex.escape() |> String.replace("\\*", ".*")
    branch =~ ~r/\A#{pattern}\z/
  end

  @doc "The place that a stage name gives, or nil."
  def place(stages, name) do
    if index = Enum.find_index(stages, &(&1["name"] == name)) do
      kind = @kinds[Enum.at(stages, index)["kind"]]
      %{kind: kind, name: name, index: index, last?: index == length(stages) - 1}
    end
  end

  @doc """
  The place of a ticket: the slowest of its parts. A part at the last stage of its
  repository does not hold the ticket back.
  """
  def slowest([]), do: nil

  def slowest(places) do
    case Enum.reject(places, & &1.last?) do
      [] -> Enum.max_by(places, &rank/1)
      waits -> Enum.min_by(waits, &rank/1)
    end
  end

  defp rank(place), do: {Enum.find_index(@order, &(&1 == place.kind)), place.index}

  @doc "Whether the work stays on the server: an integration branch can go away."
  def safe?(place), do: place.kind in [:branch, :main, :production]

  def text(%{kind: :production}), do: "in production"
  def text(%{name: name}), do: "on #{name}"
end
