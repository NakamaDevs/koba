defmodule Koba.Pulls do
  @moduledoc """
  The pull requests of all repositories, and the tickets that they belong to.
  See `docs/specs/k10-pull-requests.md`.
  """

  require Logger

  alias Koba.Pulls.Read
  alias Koba.{Flow, Repo, Workspace}

  @topic "pulls"
  @days 90
  @quiet_days 14

  def subscribe, do: Phoenix.PubSub.subscribe(Koba.PubSub, @topic)

  @doc "Reads each repository. An error keeps the last good read of that repository."
  def observe(repositories, read \\ &Koba.GitHub.Client.pulls/2) do
    last = Map.new(Repo.all(Read), &{&1.repository, &1})

    # Four at a time, so that one slow answer does not hold all others.
    failed =
      repositories
      |> Task.async_stream(&{&1, observe_one(&1, last[&1], read)},
        max_concurrency: 4,
        timeout: :infinity
      )
      |> Enum.count(fn
        {:ok, {_name, :ok}} ->
          false

        {:ok, {name, {:error, reason}}} ->
          Logger.warning("read of the pull requests of #{name} failed: #{inspect(reason)}")
          true
      end)

    Phoenix.PubSub.broadcast(Koba.PubSub, @topic, :pulls_observed)

    if failed == 0,
      do: :ok,
      else: {:error, "#{failed} of #{length(repositories)} repositories failed"}
  end

  defp observe_one(repository, last, read) do
    now = DateTime.utc_now(:second)
    oldest = DateTime.add(now, -@days, :day)
    # One hour more, because two clocks can differ.
    since = if last, do: DateTime.add(last.read_at, -1, :hour), else: oldest

    with {:ok, found} <- read.(repository, Enum.max([since, oldest], DateTime)) do
      merged = for %{"merged_at" => "" <> _} = pull <- (last && last.pulls) || [], do: pull

      pulls =
        (found ++ merged)
        |> Enum.uniq_by(& &1["number"])
        |> Enum.reject(&(&1["merged_at"] && DateTime.before?(time(&1["merged_at"]), oldest)))

      Repo.insert!(%Read{repository: repository, read_at: now, pulls: pulls},
        on_conflict: {:replace, [:read_at, :pulls]},
        conflict_target: :repository
      )

      :ok
    end
  end

  @doc "The repositories of the workspace that have an open pull request or a new push."
  def sources do
    open =
      for read <- Repo.all(Read), Enum.any?(read.pulls, &(!&1["merged_at"])), do: read.repository

    since = DateTime.add(DateTime.utc_now(), -@days, :day)

    for item <- Workspace.on_github(),
        (item["pulls"] || 0) > 0 or item["repository"] in open or
          (item["pushed_at"] && DateTime.after?(time(item["pushed_at"]), since)),
        do: item["repository"]
  end

  @doc "All pull requests, by each key that a ticket can have. See `of/3`."
  def index do
    for pull <- placed(),
        key <- keys(pull),
        reduce: %{} do
      index -> Map.update(index, key, [pull], &[pull | &1])
    end
  end

  @doc "The merged pull requests of each repository, with their place. The names are in lower case."
  def merged do
    placed()
    |> Enum.filter(& &1["merged_at"])
    |> Enum.group_by(&String.downcase(&1["repository"]))
  end

  defp placed do
    local = Workspace.local_tickets()
    config = Workspace.config()

    for read <- Repo.all(Read),
        places = places(read, local[String.downcase(read.repository)], config),
        pull <- read.pulls,
        do: Map.merge(pull, %{"repository" => read.repository, "place" => places[pull["number"]]})
  end

  # Without a clone, nothing shows whether the repository has a production tag.
  defp places(read, local, config) do
    stages =
      case local["flow"] do
        [_ | _] = stages -> stages
        _ -> config |> Flow.stages(read.repository) |> Enum.reject(&(&1["kind"] == "production"))
      end

    read.pulls
    |> Enum.filter(& &1["merged_at"])
    |> Flow.places(stages, local["facts"] || %{})
    |> Map.new()
  end

  @doc "The merged pull requests of a repository as GitHub has them."
  def merged_in(repository) do
    name = String.downcase(repository)

    for read <- Repo.all(Read),
        String.downcase(read.repository) == name,
        %{"merged_at" => "" <> _} = pull <- read.pulls,
        do: pull
  end

  @doc "The pull requests of a ticket: the stuck ones first, the merged ones last."
  def of(ticket, repository, index) do
    numbers = [ticket.number | ticket.aliases]
    links = Enum.map(ticket.links, &String.downcase/1)

    found =
      numbers
      |> Enum.map(&ticket_key(&1, repository))
      |> Enum.concat(links)
      |> Enum.flat_map(&Map.get(index, &1, []))
      |> Enum.uniq_by(& &1["url"])

    known = Enum.map(found, &String.downcase(&1["url"]))
    other = for link <- ticket.links, String.downcase(link) not in known, do: linked(link)

    found
    |> Enum.map(&load/1)
    |> Enum.concat(other)
    |> Enum.sort_by(&{order(&1.state), String.downcase(&1.repository), -&1.number})
  end

  defp ticket_key(number, repository) when is_integer(number),
    do: String.downcase("#{repository}##{number}")

  defp ticket_key(number, _repository), do: String.downcase(number)

  defp keys(pull) do
    text = "#{pull["branch"]} #{pull["title"]}"

    named =
      for [_, team, number] <- Regex.scan(~r/(?<![a-z\d])([a-z][a-z\d]*)-(\d+)(?!\d)/i, text) do
        if String.downcase(team) == "gh",
          do: "#{pull["repository"]}##{number}",
          else: "#{team}-#{number}"
      end

    in_title =
      for [_, number] <- Regex.scan(~r/(?<![\w\/])#(\d+)/, pull["title"]),
          do: "#{pull["repository"]}##{number}"

    (named ++ in_title ++ pull["closes"] ++ [pull["url"]])
    |> Enum.map(&String.downcase/1)
    |> Enum.uniq()
  end

  defp load(pull) do
    reasons = reasons(pull)

    %{
      repository: pull["repository"],
      number: pull["number"],
      title: pull["title"],
      url: pull["url"],
      base: pull["base"],
      state: state(pull, reasons),
      place: pull["place"],
      reasons: reasons,
      at: time(pull["merged_at"] || pull["updated_at"])
    }
  end

  # The address is all that the tracker has.
  defp linked(url) do
    [_, repository, number] = Regex.run(~r{github\.com/([^/]+/[^/]+)/pull/(\d+)}i, url)

    %{
      repository: repository,
      number: String.to_integer(number),
      title: nil,
      url: url,
      base: nil,
      state: :not_found,
      place: nil,
      reasons: [],
      at: nil
    }
  end

  defp state(%{"merged_at" => "" <> _}, _reasons), do: :merged
  defp state(%{"draft" => true}, _reasons), do: :draft
  defp state(_pull, []), do: :open
  defp state(_pull, _reasons), do: :stuck

  defp reasons(%{"merged_at" => "" <> _}), do: []

  defp reasons(pull) do
    quiet = DateTime.diff(DateTime.utc_now(), time(pull["updated_at"]), :day)

    Enum.filter(
      [
        pull["conflict"] && "conflict",
        pull["checks"] in ["FAILURE", "ERROR"] && "failed check",
        pull["review"] == "CHANGES_REQUESTED" && "changes requested",
        quiet >= @quiet_days && "no update for #{quiet} days"
      ],
      & &1
    )
  end

  defp order(state), do: Enum.find_index(~w(stuck open draft merged not_found)a, &(&1 == state))

  defp time(text) do
    {:ok, time, _offset} = DateTime.from_iso8601(text)
    time
  end
end
