defmodule Koba.Sessions.Checkpoint do
  @moduledoc """
  The checkpoints of one clone and their metadata.

  All data of a checkpoint and the settings of Entire are untrusted. A problem is only a kind:

  - `:missing`: the object is not on this computer
  - `:broken`: it is not the expected JSON
  - `:path`: a path that leaves the checkpoint, or that has a control character
  - `:large`: a metadata file over the limit
  """

  import Bitwise

  alias Koba.Sessions.Git

  @limit 8_000_000
  # The largest count that fits in the database, also in a sum
  @count 1_000_000_000_000
  @refs "'refs/entire/checkpoints/*:refs/entire/checkpoints/*'"
  @digits ~c"0123456789ABCDEFGHJKMNPQRSTVWXYZ"

  @doc """
  What the refs and the commits say, without a look into a checkpoint:

  - `refs`: the ID and the commit of each local checkpoint, the oldest first
  - `commits`: the commits that name a checkpoint
  - `absent`: the IDs that a commit names, and that are not on this computer
  - `legacy?`: the clone has the old format
  - `fetch`: a command that can get the checkpoints when there are none, or nil

  Gives `{:ok, nil}` for a repository without a sign of Entire. The options are those of
  `Koba.Sessions.Git`.
  """
  def scan(directory, options \\ []) do
    with {:ok, refs} <- Git.refs(directory, options),
         {:ok, legacy?} <- Git.legacy?(directory, options),
         {:ok, commits} <- Git.commits(directory, options),
         {:ok, remotes} <- Git.remotes(directory, options) do
      settings = settings(directory)
      local = MapSet.new(refs, & &1.id)
      named = commits |> Enum.flat_map(& &1.checkpoints) |> Enum.uniq()

      if refs != [] or legacy? or commits != [] or settings do
        {:ok,
         %{
           refs: refs,
           commits: commits,
           absent: Enum.reject(named, &(&1 in local)),
           legacy?: legacy?,
           fetch: if(refs == [], do: fetch(settings || %{}, remotes))
         }}
      else
        {:ok, nil}
      end
    end
  end

  @doc """
  A short text that changes when `scan/1` can have another result: with each ref, and with the
  settings of Entire. An address of a remote is not in it.
  """
  def state(directory, options \\ []) do
    with {:ok, refs} <- Git.state(directory, options) do
      state = :erlang.term_to_binary({refs, settings(directory)}, [:deterministic])
      {:ok, Base.encode16(:crypto.hash(:sha256, state), case: :lower)}
    end
  end

  @doc "Reads the metadata of these refs from `scan/1`, in the same order."
  def read(directory, refs, options \\ []) do
    Git.objects(directory, fn git -> Enum.map(refs, &checkpoint(git, &1)) end, options)
  end

  @doc "The time in a ULID, or nil when it is after the year 9999."
  def time(id) do
    milliseconds =
      id
      |> String.slice(0, 10)
      |> String.to_charlist()
      |> Enum.reduce(0, fn digit, sum ->
        (sum <<< 5) + Enum.find_index(@digits, &(&1 == digit))
      end)

    with {:ok, time} <- DateTime.from_unix(milliseconds, :millisecond),
         do: time,
         else: (_ -> nil)
  end

  defp checkpoint(git, %{id: id, sha: sha}) do
    {metadata, found} =
      with {:ok, %{"sessions" => [_ | _]} = metadata} <- json(git, sha, "metadata.json") do
        {metadata, Enum.map(metadata["sessions"], &session(git, id, sha, &1))}
      else
        {:ok, _other} -> {%{}, [{nil, [:broken]}]}
        {:error, kind} -> {%{}, [{nil, [kind]}]}
      end

    %{
      id: id,
      sha: sha,
      branch: text(metadata["branch"]),
      sessions: for({%{} = session, _problems} <- found, do: session),
      problems: found |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq()
    }
  end

  defp session(git, id, sha, %{"metadata" => place} = paths) do
    with {:ok, path} when path != nil <- path(place),
         {:ok, %{"session_id" => <<_, _::binary>> = session} = metadata} <- json(git, sha, path) do
      files = Enum.map(~w(transcript compact_transcript prompt), &path(paths[&1]))
      [transcript, compact, prompt] = Enum.map(files, &with({:ok, path} <- &1, do: path))

      {%{
         id: String.downcase(session),
         agent: text(metadata["agent"]),
         model: text(metadata["model"]),
         branch: text(metadata["branch"]),
         time: created_at(metadata["created_at"]) || time(id),
         files: for(<<_, _::binary>> = file <- list(metadata["files_touched"]), do: file),
         start: count(metadata["checkpoint_transcript_start"]),
         tokens: tokens(metadata["session_token_usage"]),
         transcript: transcript,
         compact: compact,
         prompt: prompt
       }, if(:error in files, do: [:path], else: [])}
      |> without_refused()
    else
      :error -> {nil, [:path]}
      {:error, kind} -> {nil, [kind]}
      {:ok, _other} -> {nil, [:broken]}
    end
  end

  defp session(_git, _id, _sha, _other), do: {nil, [:broken]}

  defp without_refused({session, problems}) do
    {Map.new(session, fn {key, value} -> {key, if(value != :error, do: value)} end), problems}
  end

  defp json(git, sha, path) do
    keep = fn
      _piece, :large -> :large
      piece, {size, _} when size + byte_size(piece) > @limit -> :large
      piece, {size, text} -> {size + byte_size(piece), [text, piece]}
    end

    case Git.read(git, "#{sha}:#{path}", {0, []}, keep) do
      {:ok, :large} ->
        {:error, :large}

      {:ok, {_size, text}} ->
        # The error of Jason has the text, so it stays here.
        with {:error, _} <- Jason.decode(text), do: {:error, :broken}

      {:error, kind} ->
        {:error, kind}
    end
  end

  # `/0/full.jsonl` starts at the top of the checkpoint. An absent file has an empty text.
  defp path(absent) when absent in [nil, ""], do: {:ok, nil}

  defp path(path) when is_binary(path) do
    path = String.replace_prefix(path, "/", "")
    parts = String.split(path, "/")

    if String.valid?(path) and not (path =~ ~r/[\x00-\x1f\x7f]/) and
         not Enum.any?(parts, &(&1 in ["", ".", ".."])),
       do: {:ok, path},
       else: :error
  end

  defp path(_other), do: :error

  defp text(<<_, _::binary>> = text), do: text
  defp text(_other), do: nil

  defp list(list) when is_list(list), do: list
  defp list(_other), do: []

  defp count(number) when number in 0..@count, do: number
  defp count(_other), do: nil

  defp created_at(text) when is_binary(text) do
    with {:ok, time, _offset} <- DateTime.from_iso8601(text), do: time, else: (_ -> nil)
  end

  defp created_at(_other), do: nil

  defp tokens(%{} = usage) do
    %{
      input: count(usage["input_tokens"]) || 0,
      output: count(usage["output_tokens"]) || 0,
      cache_creation: count(usage["cache_creation_tokens"]) || 0,
      cache_read: count(usage["cache_read_tokens"]) || 0
    }
  end

  defp tokens(_other), do: nil

  # A map, also when the file is broken: the file alone is a sign of Entire.
  defp settings(directory) do
    file = Path.join(directory, ".entire/settings.json")

    with {:ok, %{type: :regular, size: size}} when size <= @limit <- File.stat(file),
         {:ok, text} <- File.read(file) do
      case Jason.decode(text) do
        {:ok, %{} = settings} -> settings
        _ -> %{}
      end
    else
      {:ok, _stat} -> %{}
      {:error, _reason} -> nil
    end
  end

  defp fetch(settings, remotes) do
    options = settings["strategy_options"]

    place =
      case is_map(options) && options["checkpoint_remote"] do
        absent when absent in [nil, false] -> remote(remotes)
        %{"provider" => "github", "repo" => repo} -> address(repo, remotes)
        _other -> nil
      end

    if place, do: "git fetch --no-tags #{place} #{@refs}"
  end

  # A name that starts with `-` would be an option.
  defp remote(remotes) do
    ["origin" | remotes |> Map.keys() |> Enum.sort()]
    |> Enum.find(&(is_map_key(remotes, &1) and &1 =~ ~r/\A[a-z\d_][\w.\/-]*\z/i))
  end

  defp address(repo, remotes) do
    if is_binary(repo) and repo =~ ~r/\A[a-z\d][\w-]*\/(?!\.\.?\z)[\w.-]+\z/i do
      if String.starts_with?(remotes["origin"] || "", "https://"),
        do: "https://github.com/#{repo}.git",
        else: "git@github.com:#{repo}.git"
    end
  end
end
