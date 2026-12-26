defmodule Koba.Sessions.Filters do
  @moduledoc """
  The filters of the page of a session. A selection is a list of the names that are on. The
  database keeps one selection, the default for all sessions.
  """
  use Ecto.Schema

  alias Koba.Repo
  alias Koba.Sessions.Transcript

  @tools ~w(edits bash read skills other)
  @all ~w(prompts responses checkpoints subagents runtime steps) ++ @tools ++ ["entire"]
  @default ~w(prompts responses checkpoints subagents)

  @primary_key {:id, :integer, autogenerate: false}
  schema "session_filters" do
    field :names, {:array, :string}
  end

  def all, do: @all

  @doc "The groups of the tool calls. `entire` is not a group, but a part of them."
  def tools, do: @tools

  @doc "The selection that a page starts with."
  def default do
    case Repo.get(__MODULE__, 1) do
      nil -> @default
      saved -> known(saved.names)
    end
  end

  def save(names) do
    Repo.insert!(%__MODULE__{id: 1, names: known(names)},
      on_conflict: :replace_all,
      conflict_target: :id
    )

    :ok
  end

  @doc "The known names, in their order. A page can send another text."
  def known(names), do: Enum.filter(@all, &(&1 in names))

  @doc "True when the selection shows this entry. A step also needs the filter of the responses."
  def shows?(names, %{kind: :response} = entry),
    do: "responses" in names and ("steps" in names or not Transcript.step?(entry))

  def shows?(names, %{kind: :tool} = entry),
    do: to_string(entry.group) in names or (entry.entire? and "entire" in names)

  def shows?(names, %{kind: :prompt}), do: "prompts" in names
  def shows?(names, %{kind: :runtime}), do: "runtime" in names
  def shows?(names, %{kind: :subagent}), do: "subagents" in names
  def shows?(names, %{kind: :checkpoint}), do: "checkpoints" in names

  @doc "The number of each filter, from the counts of `Koba.Sessions.Transcript`."
  def counts(counts, checkpoints) do
    groups = Map.new(counts.groups, fn {group, count} -> {to_string(group), count} end)

    counts
    |> Map.take(~w(prompts responses subagents runtime steps entire)a)
    |> Map.new(fn {name, count} -> {to_string(name), count} end)
    |> Map.merge(groups)
    |> Map.put("checkpoints", checkpoints)
  end
end
