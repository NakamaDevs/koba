defmodule Koba.Cleanup do
  @moduledoc """
  What closed tickets left on this computer, and which of it is safe to clean.

  Koba removes nothing. See `docs/specs/k5-leftovers.md`.
  """

  alias Koba.Cleanup.{Disk, Read}
  alias Koba.{Repo, Workspace}

  @topic "cleanup"
  @id 1

  def subscribe, do: Phoenix.PubSub.subscribe(Koba.PubSub, @topic)

  def observe(disk \\ &disk/0, closed \\ &closed/0) do
    %{items: items, shared: shared} = disk.()
    save(disk: %{"items" => items, "shared" => shared}, read_at: DateTime.utc_now(:second))

    result =
      with {:ok, tickets} <- closed.() do
        save(closed: %{"tickets" => tickets})
        :ok
      end

    Phoenix.PubSub.broadcast(Koba.PubSub, @topic, :cleanup_observed)
    result
  end

  def report do
    read = Repo.get(Read, @id) || %Read{}
    by_number = Enum.group_by(read.disk["items"], & &1["number"])
    closed = read.closed["tickets"]

    tickets =
      for ticket <- closed, items = by_number[ticket["number"]] do
        Map.merge(group(items), %{
          number: ticket["number"],
          title: ticket["title"],
          url: ticket["url"],
          closed_on: String.slice(ticket["closed_at"], 0, 10)
        })
      end

    all = Enum.flat_map(tickets, & &1.items)

    %{
      tickets: Enum.sort_by(tickets, &{-&1.kb, -&1.number}),
      other: group(Map.get(by_number, nil, [])),
      closed: length(closed),
      kb: sum(all, "kb"),
      safe_kb: all |> Enum.filter(&match?({:safe, _}, verdict([&1]))) |> sum("kb"),
      shared: read.disk["shared"],
      read_at: read.read_at
    }
  end

  @doc "Whether all items are safe to clean. Only a clear answer to each question is safe."
  def verdict(items) do
    in_use = if Enum.any?(items, &(&1["in_use"] == true)), do: ["a program runs in it"], else: []

    reasons =
      count(items, "commits", "commit not in main", "commits not in main") ++
        count(items, "changes", "changed file", "changed files") ++
        if(Enum.any?(items, &(is_nil(&1["commits"]) or is_nil(&1["changes"]))),
          do: ["Git gave no answer"],
          else: []
        ) ++
        if(Enum.any?(items, &is_nil(&1["in_use"])), do: ["use is not known"], else: [])

    cond do
      in_use != [] -> {:in_use, in_use ++ reasons}
      reasons != [] -> {:check, reasons}
      true -> {:safe, []}
    end
  end

  defp count(items, field, one, many) do
    case sum(items, field) do
      0 -> []
      1 -> ["1 #{one}"]
      number -> ["#{number} #{many}"]
    end
  end

  defp group(items) do
    %{
      items: Enum.sort_by(items, &{-&1["kb"], &1["branch"]}),
      kb: sum(items, "kb"),
      build_kb: sum(items, "build_kb"),
      verdict: verdict(items)
    }
  end

  defp sum(items, field), do: items |> Enum.map(&(&1[field] || 0)) |> Enum.sum()

  defp disk do
    repository = Application.fetch_env!(:koba, :repository)
    directory = Workspace.clone(repository)

    %{
      items: if(directory, do: Disk.items(directory), else: []),
      shared: Disk.shared(Application.fetch_env!(:koba, :shared_caches), repository)
    }
  end

  defp closed, do: Koba.GitHub.Client.closed(Application.fetch_env!(:koba, :repository))

  defp save(changes) do
    %Read{id: @id}
    |> struct!(changes)
    |> Repo.insert!(on_conflict: {:replace, Keyword.keys(changes)}, conflict_target: :id)
  end
end
