defmodule Koba.Sessions.Git do
  @moduledoc """
  Reads the checkpoints of Entire from the Git data of a clone.

  It changes nothing and uses no network, also in a partial clone. An error is only a kind,
  `:git` or `:timeout`, because the text of Git can have a path or an ID.

  Each function takes `:timeout` in milliseconds, and `:nice` for work that can wait.
  """

  # `protocol.allow` also stops a fetch of a Git that does not know GIT_NO_LAZY_FETCH.
  @options ~w(--no-optional-locks -c protocol.allow=never -c log.showSignature=false)
  @variables %{"GIT_NO_LAZY_FETCH" => "1", "GIT_TERMINAL_PROMPT" => "0", "TZ" => "UTC"}
  @timeout 60_000

  @ulid ~r/\A[0-7][0-9A-HJKMNP-TV-Z]{25}\z/
  @fields 4

  @doc "The ID of a checkpoint in upper case, or nil when the text is not a ULID."
  def id(text) do
    id = String.upcase(text)
    if id =~ @ulid, do: id
  end

  @doc "Each local checkpoint with the commit of its ref, the oldest first."
  def refs(directory, options \\ []) do
    arguments = ["for-each-ref", "--format=%(objectname) %(refname)", "refs/entire/checkpoints"]

    with {:ok, text} <- run(directory, arguments, options) do
      refs =
        for line <- String.split(text, "\n", trim: true),
            [sha, "refs/entire/checkpoints/" <> name] <- [String.split(line, " ", parts: 2)],
            [_shard, name] <- [String.split(name, "/")],
            id = id(name),
            do: %{id: id, sha: sha}

      {:ok, refs |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)}
    end
  end

  @doc "All refs and HEAD, as one text. An error also means that the clone has no ref."
  def state(directory, options \\ []), do: run(directory, ~w(show-ref --head), options)

  @doc "True when the clone has the old format, a branch with all checkpoints."
  def legacy?(directory, options \\ []) do
    places = ~w(refs/heads refs/remotes/*)
    arguments = ["for-each-ref" | Enum.map(places, &(&1 <> "/entire/checkpoints/v1"))]
    with {:ok, text} <- run(directory, arguments, options), do: {:ok, text != ""}
  end

  @doc "The commits that name a checkpoint, with their message. The branches of Entire are not in it."
  def commits(directory, options \\ []) do
    # Git refuses HEAD in a repository without a commit.
    head =
      case run(directory, ~w(rev-parse -q --verify HEAD), options) do
        {:ok, _sha} -> ["HEAD"]
        {:error, _} -> []
      end

    arguments =
      ~w(log -i --grep=^Entire-Checkpoint: --encoding=UTF-8) ++
        ["--format=%H%x00%cI%x00%(trailers:key=Entire-Checkpoint,valueonly)%x00%B%x00"] ++
        ~w(--exclude=entire/* --branches --exclude=*/entire/* --remotes --tags) ++ head

    with {:ok, text} <- run(directory, arguments, options) do
      commits =
        for [sha, time, names, message] <-
              text |> String.split("\0") |> Enum.chunk_every(@fields, @fields, :discard),
            ids = names |> String.split() |> Enum.map(&id/1) |> Enum.filter(& &1),
            ids != [],
            {:ok, time, _offset} <- [DateTime.from_iso8601(time)] do
          message = String.replace_invalid(message)
          %{sha: String.trim(sha), time: time, checkpoints: Enum.uniq(ids), message: message}
        end

      {:ok, commits}
    end
  end

  @doc "The address of each remote. An address can have a password: do not show it."
  def remotes(directory, options \\ []) do
    case run(directory, ["config", "-z", "--get-regexp", "^remote\\..*\\.url$"], options) do
      {:ok, text} ->
        remotes =
          for entry <- String.split(text, "\0", trim: true),
              [key, url] <- [String.split(entry, "\n", parts: 2)],
              do: {key |> String.replace_prefix("remote.", "") |> String.slice(0..-5//1), url}

        # The first address of a remote is the one that a fetch uses.
        {:ok, remotes |> Enum.reverse() |> Map.new()}

      # Git also gives an error when there is no remote.
      {:error, :git} ->
        {:ok, %{}}

      {:error, :timeout} ->
        {:error, :timeout}
    end
  end

  @doc """
  The ID of the object of each file in a commit, by path.

  It does not ask for the sizes: in a partial clone, Git needs the object for that.
  """
  def files(directory, sha, options \\ []) do
    with {:ok, text} <- run(directory, ["ls-tree", "-r", "-z", "--full-tree", sha], options) do
      {:ok,
       for entry <- String.split(text, "\0", trim: true),
           [about, path] = String.split(entry, "\t", parts: 2),
           [_mode, "blob", object] <- [String.split(about, " ")],
           into: %{} do
         {path, object}
       end}
    end
  end

  @doc """
  Calls `fun` with one open `git cat-file`, for `read/4`. Gives `{:ok, result}`.

  The time limit is for the full call.
  """
  def objects(directory, fun, options \\ []) do
    # A write to a Git that ended at once would also end this process.
    with {:ok, _} <- run(directory, ~w(rev-parse --git-dir), options) do
      opened(directory, ~w(cat-file --batch), options, fun)
    end
  end

  @doc """
  Reads one file. `name` is the ID of its object, or `<commit>:<path>` with a path that has
  no control character. `fun` gets each piece of the file and the result so far.

  `:missing` means that the object is not on this computer, or that there is no such file.
  """
  def read({port, deadline}, name, result, fun) do
    true = Port.command(port, [name, "\n"])
    {header, rest} = header(port, deadline, "")

    case Regex.run(~r/\A[0-9a-f]{40,64} (\w+) (\d+)\z/, header) do
      [_, "blob", size] ->
        {:ok, body(port, deadline, rest, String.to_integer(size), result, fun)}

      [_, _type, size] ->
        body(port, deadline, rest, String.to_integer(size), nil, fn _, _ -> nil end)
        {:error, :broken}

      nil ->
        {:error, :missing}
    end
  end

  defp header(port, deadline, text) do
    case String.split(text, "\n", parts: 2) do
      [header, rest] -> {header, rest}
      [_] -> header(port, deadline, text <> data!(port, deadline))
    end
  end

  # Git writes a newline after each object.
  defp body(_port, _deadline, "\n", 0, result, _fun), do: result

  defp body(port, deadline, "", left, result, fun),
    do: body(port, deadline, data!(port, deadline), left, result, fun)

  defp body(port, deadline, data, left, result, fun) when byte_size(data) <= left,
    do: body(port, deadline, "", left - byte_size(data), fun.(data, result), fun)

  defp body(port, deadline, data, left, result, fun) when left > 0 do
    <<piece::binary-size(^left), rest::binary>> = data
    body(port, deadline, rest, 0, fun.(piece, result), fun)
  end

  defp data!(port, deadline) do
    case next(port, deadline) do
      {:data, data} -> data
      {:exit_status, _status} -> throw({__MODULE__, :git})
    end
  end

  defp run(directory, arguments, options),
    do: opened(directory, arguments, options, &collect(&1, []))

  defp collect({port, deadline} = git, output) do
    case next(port, deadline) do
      {:data, data} -> collect(git, [output, data])
      {:exit_status, 0} -> IO.iodata_to_binary(output)
      {:exit_status, _} -> throw({__MODULE__, :git})
    end
  end

  defp next(port, deadline) do
    receive do
      {^port, message} -> message
    after
      max(deadline - now(), 0) -> throw({__MODULE__, :timeout})
    end
  end

  # Git ends when its input closes, so it also ends with this process.
  defp opened(directory, arguments, options, fun) do
    deadline = now() + (options[:timeout] || @timeout)
    program = if options[:nice], do: "nice git", else: "git"

    port =
      Port.open({:spawn_executable, "/bin/sh"}, [
        :binary,
        :exit_status,
        args:
          ["-c", ~s(exec #{program} "$@" 2>/dev/null), "git"] ++
            @options ++ ["-C", directory | arguments],
        env: environment()
      ])

    try do
      {:ok, fun.({port, deadline})}
    catch
      {__MODULE__, kind} ->
        if kind == :timeout, do: stop(port)
        {:error, kind}
    after
      close(port)
    end
  end

  # `git log` does not look at its input.
  defp stop(port) do
    with {:os_pid, pid} <- Port.info(port, :os_pid),
         do: System.cmd("kill", [to_string(pid)], stderr_to_stdout: true)
  end

  defp close(port) do
    if Port.info(port), do: Port.close(port)
    flush(port)
  rescue
    # The port closed by itself after the look.
    ArgumentError -> flush(port)
  end

  defp flush(port) do
    receive do
      {^port, _} -> flush(port)
      {:EXIT, ^port, _} -> flush(port)
    after
      0 -> :ok
    end
  end

  defp environment do
    removed =
      for {name, _} <- System.get_env(),
          name not in Koba.Command.kept(),
          !is_map_key(@variables, name),
          do: {String.to_charlist(name), false}

    removed ++
      for({name, value} <- @variables, do: {String.to_charlist(name), String.to_charlist(value)})
  end

  defp now, do: System.monotonic_time(:millisecond)
end
