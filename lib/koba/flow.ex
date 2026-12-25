defmodule Koba.Flow do
  @moduledoc """
  The stages from a merged pull request to production, and how far work is.
  See `docs/specs/k11-flow.md`.

  A stage is a map with text keys, because it goes to the database. Its kind is
  `shared` for a pattern such as `integration/*`, `branch` for a branch before the
  last one, `main` for the last branch, or `production` for a tag.
  """

  alias Koba.Config

  @order [:gone, :other, :shared, :branch, :main, :production]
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
  The farthest stage of each merged pull request, by number.

  The names of the branches give the way, and `facts` from
  `Koba.Workspace.Local.facts/3` can overrule them. `safe?` is true only when Git
  shows each part of the way to a stage that stays on the server.
  """
  def places(pulls, stages, facts) do
    from = pulls |> Enum.reject(& &1["fork"]) |> Enum.group_by(& &1["branch"])
    gone = MapSet.new(facts["gone"] || [])
    lost = MapSet.new(facts["lost"] || [])
    unread = MapSet.new(facts["unread"] || [])
    last = length(stages) - 1

    # The newest first: each later pull request has its result already.
    pulls
    |> Enum.sort_by(&{&1["merged_at"], &1["number"]}, :desc)
    |> Enum.reduce(%{}, fn pull, done ->
      number = pull["number"]
      by_git = by_git(pull, stages, facts["merged"] || %{})
      by_name = if number in gone, do: -1, else: by_name(pull, stages)

      own =
        if by_git > by_name,
          do: {by_git, Enum.at(stages, by_git)["name"]},
          else: {by_name, pull["base"]}

      branches = if pull["fork"], do: [pull["base"]], else: [pull["base"], pull["branch"]]

      next =
        for branch <- branches,
            next <- Map.get(from, branch, []),
            found = done[next["number"]],
            MapSet.size(lost) == 0 or "#{number}>#{next["number"]}" not in lost,
            do: {found, next["number"] not in unread}

      place = Enum.max_by([own | Enum.map(next, fn {found, _} -> found.place end)], &elem(&1, 0))
      proof = Enum.max([by_git | for({found, true} <- next, do: found.proof)])
      Map.put(done, number, %{place: place, proof: proof, gone?: number in gone})
    end)
    |> then(fn done ->
      for pull <- pulls do
        %{place: {index, name}, proof: proof, gone?: gone?} = done[pull["number"]]

        kind =
          cond do
            index >= 0 -> kind(stages, index)
            gone? -> :gone
            true -> :other
          end

        # A branch that is no stage has its own name, not the name of another branch.
        name = if index < 0, do: pull["base"], else: name
        safe? = proof >= 0 and kind(stages, proof) in [:branch, :main, :production]

        {pull["number"],
         %{kind: kind, name: name, index: index, last?: index == last, safe?: safe?}}
      end
    end)
  end

  defp kind(stages, index), do: @kinds[Enum.at(stages, index)["kind"]]

  defp by_name(pull, stages), do: Enum.find_index(stages, &on?(&1, pull["base"])) || -1

  # When a stage has the last commit of the source branch, it has all of its work.
  defp by_git(pull, stages, merged) do
    [pull["merge_commit"], pull["head"]]
    |> Enum.map(fn sha -> Enum.find_index(stages, &(&1["name"] == merged[sha])) || -1 end)
    |> Enum.max()
  end

  defp on?(%{"kind" => "production"}, _branch), do: false

  defp on?(%{"name" => name}, branch) do
    pattern = name |> Regex.escape() |> String.replace("\\*", ".*")
    branch =~ ~r/\A#{pattern}\z/
  end

  @doc "The place that a stage name gives, or nil."
  def place(stages, name) do
    if index = Enum.find_index(stages, &(&1["name"] == name)) do
      %{kind: kind(stages, index), name: name, index: index, last?: index == length(stages) - 1}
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

  def text(%{kind: :production}), do: "in production"
  def text(%{kind: :gone, name: name}), do: "no longer on #{name}"
  def text(%{name: name}), do: if(name =~ "*", do: "on a branch #{name}", else: "on #{name}")
end
