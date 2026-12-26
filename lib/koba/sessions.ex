defmodule Koba.Sessions do
  @moduledoc """
  The index of the agent sessions in the local clones. See `docs/specs/k26-sessions.md`.

  A read has two steps. `observe/1` reads the metadata of the new checkpoints, one repository
  after the other. `read_titles/1` then reads the transcripts that changed, one after the other.

  The data is untrusted and private. So a log and a run have only counts and kinds of errors.
  """

  import Ecto.Query, only: [from: 2]
  require Logger

  alias Koba.{Repo, Workspace}
  alias Koba.Sessions.{Checkpoint, Commit, Git, Repository, Rules, SavedCheckpoint}
  alias Koba.Sessions.{Session, Transcript}
  alias Koba.Workspace.Local

  @topic "sessions"
  # Koba saves the result of this many checkpoints at a time.
  @part 200
  # PostgreSQL permits 65,535 values in one statement.
  @rows 1000
  @text 250
  # Another read can have another result for the same commit.
  @again ~w(missing git timeout)
  @git [nice: true]

  def subscribe, do: Phoenix.PubSub.subscribe(Koba.PubSub, @topic)

  # The list

  @doc "The newest sessions, of one repository or of all. `last` is the last one that you have."
  def list(repository, limit, last \\ nil) do
    query = from s in Session, order_by: [desc: s.last_at, desc: s.id], limit: ^limit
    query = if repository, do: from(s in query, where: s.repository == ^repository), else: query

    query =
      if last,
        do:
          from(s in query,
            where: s.last_at < ^last.last_at or (s.last_at == ^last.last_at and s.id < ^last.id)
          ),
        else: query

    Repo.all(query)
  end

  @doc """
  Each repository with a sign of Entire: its last read, the count of its `sessions` and of
  those that are `unread`, and the count of the checkpoints for each kind of problem.
  """
  def repositories do
    problems =
      Repo.all(
        from c in SavedCheckpoint,
          where: c.problems != ^[],
          distinct: true,
          select: {c.repository, c.checkpoint, c.problems}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 2))

    counts =
      Repo.all(
        from s in Session,
          group_by: s.repository,
          select: {s.repository, {count(), filter(count(), is_nil(s.read_sha))}}
      )
      |> Map.new()

    for row <-
          Repo.all(
            from r in Repository, where: r.entire, order_by: fragment("lower(?)", r.repository)
          ) do
      {sessions, unread} = counts[row.repository] || {0, 0}

      row
      |> Map.from_struct()
      |> Map.merge(%{
        sessions: sessions,
        unread: unread,
        problems: (problems[row.repository] || []) |> List.flatten() |> Enum.frequencies()
      })
    end
  end

  @doc "The time of the last good read of a clone, also of one without Entire, or nil."
  def read_at, do: Repo.aggregate(Repository, :max, :read_at)

  # One session

  @doc "The session with this ID of its row, also from the text of a URL, or nil."
  def get(id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} -> get(id)
      _ -> nil
    end
  end

  def get(id) when id in 1..9_223_372_036_854_775_807, do: Repo.get(Session, id)
  def get(_id), do: nil

  @doc "The folder of the clone of a session, or nil."
  def folder(session) do
    Enum.find_value(Workspace.folders(), fn {name, folder} ->
      if name == session.repository, do: folder
    end)
  end

  @doc "The format and the objects of the newest transcript, as `Transcript.source/2`."
  def source(session, folder, options \\ [])
  def source(_session, nil, _options), do: {:error, :missing}

  def source(session, folder, options) do
    source =
      Repo.one(
        from c in SavedCheckpoint,
          where: c.session_id == ^session.id and c.sha == ^session.sha,
          limit: 1,
          select: map(c, [:agent, :transcript, :compact])
      )

    with %{} <- source,
         {:ok, files} <- Git.files(folder, session.sha, options) do
      Transcript.source(source, files)
    else
      nil -> {:error, :missing}
      error -> error
    end
  end

  @doc """
  The checkpoints of a session, the oldest first, each with the `commits` that name it. A commit
  has its `sha` and its `tickets`.
  """
  def checkpoints(session) do
    fields = [:checkpoint, :sha, :time, :start, :files]

    checkpoints =
      Repo.all(
        from c in SavedCheckpoint, where: c.session_id == ^session.id, select: map(c, ^fields)
      )
      |> Enum.sort_by(& &1.checkpoint)

    ids = Enum.map(checkpoints, & &1.checkpoint)

    commits =
      Repo.all(
        from c in Commit,
          where: c.repository == ^session.repository,
          where: fragment("? && ?", c.checkpoints, ^ids),
          order_by: [c.time, c.sha],
          select: map(c, [:sha, :tickets, :checkpoints])
      )

    for checkpoint <- checkpoints do
      named = Enum.filter(commits, &(checkpoint.checkpoint in &1.checkpoints))
      Map.put(checkpoint, :commits, Enum.map(named, &Map.take(&1, [:sha, :tickets])))
    end
  end

  # The read

  @doc "The steps of a read, for `Koba.Tasks.record/3`."
  def steps(folders \\ Workspace.folders()) do
    [{"checkpoints", fn -> observe(folders) end}, {"titles", fn -> read_titles(folders) end}]
  end

  @doc """
  Reads the new checkpoints of these repositories, as `Koba.Workspace.folders/0` gives them. An
  error keeps the last good read of that repository.
  """
  def observe(folders) do
    # No folder at all is a workspace that Koba could not read.
    if folders != [] do
      names = Enum.map(folders, &elem(&1, 0))
      Repo.delete_all(from r in Repository, where: r.repository not in ^names)
    end

    teams = Workspace.config()["linear"]["teams"]

    results =
      for {repository, folder} <- folders do
        result = apart(fn -> observe_one(repository, folder, teams) end)
        with {:error, kind} <- result, do: failed(repository, kind)
        result
      end

    found = for {:ok, %{} = counts} <- results, do: counts
    errors = for {:error, kind} <- results, do: kind
    broadcast()

    if errors == [] do
      total = found |> Enum.map(& &1.total) |> Enum.sum()
      new = found |> Enum.map(& &1.new) |> Enum.sum()

      {:ok,
       "#{count(length(found), "repository", "repositories")} with Entire, " <>
         "#{count(total, "checkpoint")}, #{new} new"}
    else
      {:error,
       "#{length(errors)} of #{count(length(folders), "repository", "repositories")} " <>
         "failed: #{kinds(errors)}"}
    end
  end

  # Only a repository that is in the index can show its error.
  defp failed(repository, kind) do
    Repo.update_all(from(r in Repository, where: r.repository == ^repository),
      set: [error: to_string(kind)]
    )
  end

  defp observe_one(repository, folder, teams) do
    # First the state, so that a change during the read causes one more.
    state =
      with {:ok, state} <- Checkpoint.state(folder, @git),
           do: Enum.join([state, Rules.version() | teams], " "),
           else: (_ -> nil)

    saved = Repo.get(Repository, repository)

    if state && saved && saved.state == state && final?(saved),
      do: same(saved),
      else: scan(repository, folder, teams, state)
  end

  # The command depends on the remotes, and a missing object can come without a new ref.
  defp final?(saved) do
    saved.fetch == nil and
      not Repo.exists?(
        from c in SavedCheckpoint,
          where: c.repository == ^saved.repository and "missing" in c.problems
      )
  end

  defp same(saved) do
    saved
    |> Ecto.Changeset.change(read_at: DateTime.utc_now(:second), error: nil)
    |> Repo.update!()

    query = from c in SavedCheckpoint, where: c.repository == ^saved.repository
    total = Repo.one(from c in query, select: count(c.checkpoint, :distinct))
    {:ok, if(saved.entire, do: %{total: total, new: 0})}
  end

  defp scan(repository, folder, teams, state) do
    now = DateTime.utc_now(:second)

    case Checkpoint.scan(folder, @git) do
      {:ok, nil} ->
        Repo.transact(fn ->
          Repo.delete_all(from r in Repository, where: r.repository == ^repository)

          Repo.insert(%Repository{
            repository: repository,
            entire: false,
            state: state,
            read_at: now
          })
        end)

        {:ok, nil}

      {:ok, scan} ->
        Repo.insert!(%Repository{repository: repository}, on_conflict: :nothing)
        forget(repository, scan.refs)
        save_commits(repository, scan.commits, teams)

        with {:ok, new} <- save_checkpoints(repository, folder, scan.refs) do
          Repo.insert!(
            %Repository{
              repository: repository,
              state: state,
              read_at: now,
              legacy: scan.legacy?,
              fetch: scan.fetch,
              absent: scan.absent
            },
            on_conflict: :replace_all,
            conflict_target: :repository
          )

          {:ok, %{total: length(scan.refs), new: new}}
        end

      {:error, kind} ->
        {:error, kind}
    end
  end

  # The checkpoints whose ref is gone
  defp forget(repository, refs) do
    ids = Enum.map(refs, & &1.id)

    Repo.transact(fn ->
      {_, touched} =
        Repo.delete_all(
          from c in SavedCheckpoint,
            where: c.repository == ^repository and c.checkpoint not in ^ids,
            select: c.session_id
        )

      {:ok, group(touched)}
    end)
  end

  defp save_commits(repository, commits, teams) do
    rows =
      for commit <- commits do
        %{
          repository: repository,
          sha: commit.sha,
          time: DateTime.truncate(commit.time, :second),
          checkpoints: commit.checkpoints,
          tickets: Local.tickets(commit.message, teams)
        }
      end

    fields = [:repository, :sha, :time, :checkpoints, :tickets]

    saved =
      Repo.all(from c in Commit, where: c.repository == ^repository, select: map(c, ^fields))

    if Enum.sort_by(saved, & &1.sha) != Enum.sort_by(rows, & &1.sha) do
      Repo.transact(fn ->
        Repo.delete_all(from c in Commit, where: c.repository == ^repository)
        {:ok, insert(Commit, rows)}
      end)
    end
  end

  # Gives the count of the checkpoints that are new, or that have a new commit.
  defp save_checkpoints(repository, folder, refs) do
    saved =
      Repo.all(
        from c in SavedCheckpoint,
          where: c.repository == ^repository,
          select: {c.checkpoint, {c.sha, c.version, c.problems}}
      )

    old = Map.new(saved)
    sizes = Enum.frequencies_by(saved, &elem(&1, 0))

    refs
    |> Enum.reject(&known?(old[&1.id], &1.sha))
    |> Enum.chunk_every(@part)
    |> Enum.reduce_while({:ok, 0}, fn part, {:ok, new} ->
      case Checkpoint.read(folder, part, @git) do
        {:ok, checkpoints} ->
          changed =
            for checkpoint <- checkpoints,
                rows = rows(repository, checkpoint),
                [%{sha: sha, version: version, problems: problems} | _] = rows,
                old[checkpoint.id] != {sha, version, problems} or
                  sizes[checkpoint.id] != length(rows),
                do: {checkpoint.id, rows}

          replace(repository, changed)
          {:cont, {:ok, new + length(changed)}}

        error ->
          {:halt, error}
      end
    end)
  end

  defp known?({sha, version, problems}, sha),
    do: version == Rules.version() and "missing" not in problems

  defp known?(_old, _sha), do: false

  defp replace(_repository, []), do: :ok

  defp replace(repository, changed) do
    {ids, rows} = Enum.unzip(changed)
    rows = List.flatten(rows)

    Repo.transact(fn ->
      {_, before} =
        Repo.delete_all(
          from c in SavedCheckpoint,
            where: c.repository == ^repository and c.checkpoint in ^ids,
            select: c.session_id
        )

      names = for %{session: "" <> _ = name} <- rows, uniq: true, do: name
      insert(Session, Enum.map(names, &%{repository: repository, session: &1}))

      sessions =
        Repo.all(
          from s in Session,
            where: s.repository == ^repository and s.session in ^names,
            select: {s.session, s.id}
        )
        |> Map.new()

      insert(
        SavedCheckpoint,
        for(
          row <- rows,
          do: row |> Map.delete(:session) |> Map.put(:session_id, sessions[row.session])
        )
      )

      {:ok, group(before ++ Map.values(sessions))}
    end)

    broadcast()
  end

  defp insert(schema, rows) do
    for part <- Enum.chunk_every(rows, @rows),
        do: Repo.insert_all(schema, part, on_conflict: :nothing)
  end

  # A session gets the data of its newest checkpoint. Without a checkpoint, it goes away.
  defp group(ids) do
    ids = ids |> Enum.reject(&is_nil/1) |> Enum.uniq()
    fields = [:session_id, :checkpoint, :sha, :agent, :model, :branch, :time, :tokens]

    groups =
      Repo.all(from c in SavedCheckpoint, where: c.session_id in ^ids, select: map(c, ^fields))
      |> Enum.group_by(& &1.session_id)

    Repo.delete_all(from s in Session, where: s.id in ^(ids -- Map.keys(groups)))

    for {id, checkpoints} <- groups do
      [newest | _] = checkpoints = Enum.sort_by(checkpoints, & &1.checkpoint, :desc)
      # An older checkpoint can say what the newest one leaves out, but its tokens are too few.
      first = fn key -> Enum.find_value(checkpoints, & &1[key]) end

      Repo.update_all(from(s in Session, where: s.id == ^id),
        set: [
          agent: first.(:agent),
          model: first.(:model),
          branch: first.(:branch),
          started_at: List.last(checkpoints).time,
          last_at: newest.time,
          checkpoints: length(checkpoints),
          tokens: newest.tokens,
          sha: newest.sha
        ]
      )
    end
  end

  defp rows(repository, checkpoint) do
    named = for session <- checkpoint.sessions, name?(session.id), do: session
    refused = if length(named) < length(checkpoint.sessions), do: [:broken], else: []

    row = %{
      repository: repository,
      checkpoint: checkpoint.id,
      sha: checkpoint.sha,
      version: Rules.version(),
      problems: Enum.map(Enum.uniq(checkpoint.problems ++ refused), &to_string/1)
    }

    case Enum.uniq_by(named, & &1.id) do
      [] ->
        [Map.merge(row, %{session: nil, files: []})]

      sessions ->
        for session <- sessions do
          Map.merge(row, %{
            session: session.id,
            agent: text(session.agent),
            model: text(session.model),
            branch: text(session.branch || checkpoint.branch),
            time: time(session.time, checkpoint.id),
            start: session.start,
            tokens: session.tokens,
            files: Enum.map(session.files, &String.replace(&1, "\0", "")),
            transcript: session.transcript,
            compact: session.compact
          })
        end
    end
  end

  # PostgreSQL refuses a zero byte, and a long text in an index.
  defp name?(id), do: byte_size(id) <= @text and not String.contains?(id, "\0")

  defp text(nil), do: nil

  defp text(text) do
    text = text |> String.replace(~r/[\x00-\x1f\x7f]/, "") |> String.slice(0, @text)
    if text != "", do: text
  end

  # Each row needs a time for its place in the list, also when the data is not possible.
  defp time(%{year: year} = time, _id) when year in 1970..9999,
    do: %{time | microsecond: {elem(time.microsecond, 0), 6}}

  defp time(_time, id) do
    case Checkpoint.time(id) do
      nil -> ~U[1970-01-01 00:00:00.000000Z]
      time -> %{time | microsecond: {elem(time.microsecond, 0), 6}}
    end
  end

  # The titles

  @doc """
  Reads the transcript of each session with a new checkpoint, or with old rules: the newest
  session first, one at a time.
  """
  def read_titles(folders) do
    folders = Map.new(folders)

    sessions =
      Repo.all(
        from s in Session,
          join: r in Repository,
          on: r.repository == s.repository,
          where: is_nil(r.error) and r.repository in ^Map.keys(folders),
          where:
            is_nil(s.read_sha) or s.read_sha != s.sha or s.read_version != ^Rules.version() or
              s.problem in @again,
          order_by: [desc: s.last_at, desc: s.id]
      )

    results = Enum.map(sessions, &read_title(&1, folders[&1.repository]))
    errors = for {:error, kind} <- results, do: kind
    text = "#{count(length(results) - length(errors), "title")} read"

    {:ok,
     if(errors == [], do: text, else: "#{text}, #{length(errors)} not readable: #{kinds(errors)}")}
  end

  defp read_title(session, folder) do
    result = apart(fn -> transcript(session, folder) end)

    changes =
      case result do
        {:ok, transcript} -> [title: transcript.title, counts: transcript.counts, problem: nil]
        # The title of an older checkpoint is still a good one.
        {:error, kind} -> [problem: to_string(kind)]
      end

    changed =
      session
      |> Ecto.Changeset.change(changes ++ [read_sha: session.sha, read_version: Rules.version()])

    # A session that is gone in the meantime is no error.
    if changed.changes != %{} do
      Repo.update!(changed, allow_stale: true)
      broadcast()
    end

    result
  end

  defp transcript(session, folder) do
    with {:ok, {format, objects}} <- source(session, folder, @git),
         {:ok, state} <-
           Transcript.read(
             folder,
             objects,
             Transcript.new(format),
             &Transcript.feed(&2, &1),
             @git
           ) do
      {:ok, state |> Transcript.finish() |> Map.take([:title, :counts])}
    end
  end

  # Its own process, so that the memory goes away after each part. The pages of Koba come before
  # its work. An error can have private text, so only its kind gets out.
  defp apart(work) do
    Task.async(fn ->
      Process.flag(:priority, :low)

      try do
        work.()
      rescue
        error ->
          Logger.warning("a read of the agent sessions failed: #{inspect(error.__struct__)}")
          {:error, :failed}
      catch
        kind, _reason ->
          Logger.warning("a read of the agent sessions failed: #{kind}")
          {:error, :failed}
      end
    end)
    |> Task.await(:infinity)
  end

  defp kinds(errors), do: errors |> Enum.uniq() |> Enum.sort() |> Enum.join(", ")

  defp count(number, word, many \\ nil)
  defp count(1, word, _many), do: "1 #{word}"
  defp count(number, word, many), do: "#{number} #{many || word <> "s"}"

  defp broadcast, do: Phoenix.PubSub.broadcast(Koba.PubSub, @topic, :sessions_observed)
end
