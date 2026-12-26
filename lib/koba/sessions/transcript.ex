defmodule Koba.Sessions.Transcript do
  @moduledoc """
  Reads the transcript of a session, one line at a time.

  The result has no text except the title. An entry has the places of its lines in the raw
  text, and `content/3` reads the text there. So the index does not need the raw text, and a
  page decodes only the entries that it shows.

  An entry has:

  - `kind`: `:prompt`, `:runtime`, `:response`, `:tool`, or `:subagent`
  - `id`: the ID of the message or of the call, or nil
  - `line`: the number of its first line, from 0
  - `time`: the time of its first line, or nil
  - `places`: the position and the size of each of its lines, in bytes
  - `text?` and `thinking?` for a response: it has a text, or thinking, that is not empty
  - `tool`, `group`, `entire?`, and `result`, the place of the result or nil, for a call

  The data is untrusted. An error is only a kind, and never has a text of the transcript.
  """

  alias Koba.Sessions.{Git, Rules}

  @groups ~w(edits bash read skills other)a

  # The files

  @doc """
  The format of the transcript, `:full` or `:compact`, and the objects of its parts in order.
  `files` comes from `Git.files/3`. `:absent` means that the checkpoint has no transcript, and
  `:broken` that a part is absent.
  """
  def source(session, files) do
    full = if session.agent == "Claude Code", do: parts(files, session.transcript), else: []

    cond do
      full == :broken -> {:error, :broken}
      full != [] -> {:ok, {:full, full}}
      object = files[session.compact] -> {:ok, {:compact, [object]}}
      true -> {:error, :absent}
    end
  end

  @doc """
  The transcript of the subagent of a call, as `source/2`. It looks in the commits of the
  checkpoints in their order, so give the newest one first.
  """
  def subagent(directory, commits, call) do
    Enum.reduce_while(commits, {:error, :absent}, fn sha, absent ->
      with {:ok, files} <- Git.files(directory, sha),
           [_ | _] = parts <- parts(files, agent_file(files, "tasks/#{call}/agent-")) do
        {:halt, {:ok, {:full, parts}}}
      else
        [] -> {:cont, absent}
        :broken -> {:halt, {:error, :broken}}
        {:error, kind} -> {:halt, {:error, kind}}
      end
    end)
  end

  defp agent_file(files, start) do
    files
    |> Map.keys()
    |> Enum.filter(&(String.starts_with?(&1, start) and String.ends_with?(&1, ".jsonl")))
    |> Enum.min(fn -> nil end)
  end

  defp parts(_files, nil), do: []

  defp parts(files, path) do
    more =
      for {file, object} <- files,
          String.starts_with?(file, path <> "."),
          [_, number] <- [Regex.run(~r/\A\.(\d{1,9})\z/, String.replace_prefix(file, path, ""))],
          do: {String.to_integer(number), object}

    {numbers, objects} = more |> Enum.sort() |> Enum.unzip()

    cond do
      more == [] ->
        List.wrap(files[path])

      is_map_key(files, path) and numbers == Enum.to_list(1..length(more)) ->
        [files[path] | objects]

      true ->
        :broken
    end
  end

  @doc "Reads the parts in this clone, as `pieces/4`. `options` are those of `Git.objects/3`."
  def read(directory, objects, result, fun, options \\ []) do
    with {:ok, read} <- Git.objects(directory, &pieces(&1, objects, result, fun), options),
         do: read
  end

  @doc """
  Reads the parts as one text. `fun` gets each piece and the result so far, as in `Git.read/4`.
  A part can end without a newline, and then this adds one before the next part.
  """
  def pieces(git, objects, result, fun) do
    Enum.reduce_while(objects, {:ok, {result, "\n"}}, fn object, {:ok, {result, last}} ->
      start = if last == "\n", do: result, else: fun.("\n", result)

      read =
        Git.read(git, object, {start, "\n"}, fn piece, {result, _last} ->
          {fun.(piece, result), binary_part(piece, byte_size(piece), -1)}
        end)

      if match?({:ok, _}, read), do: {:cont, read}, else: {:halt, read}
    end)
    |> case do
      {:ok, {result, _last}} -> {:ok, result}
      error -> error
    end
  end

  # The lines

  @doc """
  The start of a read, for `feed/2` and `finish/1`. With `subagent: true`, the text is the
  transcript of a subagent.
  """
  def new(format, options \\ []) when format in [:full, :compact] do
    %{
      format: format,
      subagent?: options[:subagent] == true,
      rest: [],
      line: 0,
      offset: 0,
      order: [],
      entries: %{},
      ai_title: nil,
      prompt: nil,
      left_out: %{broken: 0, unknown: 0, sidechain: 0}
    }
  end

  @doc "Adds a piece of the raw text. A line can start in one piece and end in another one."
  def feed(state, piece) do
    [first | others] = :binary.split(piece, "\n", [:global])
    feed_lines(%{state | rest: [state.rest | first]}, others)
  end

  defp feed_lines(state, []), do: state

  defp feed_lines(state, [next | others]) do
    text = IO.iodata_to_binary(state.rest)
    size = byte_size(text)
    state = line(state, text, {state.offset, size})

    feed_lines(
      %{state | rest: next, line: state.line + 1, offset: state.offset + size + 1},
      others
    )
  end

  @doc """
  The entries in the order of the transcript, the title or nil, the counts, the number of lines,
  and the lines that are left out: `broken`, with an `unknown` type, or of a `sidechain`.
  """
  def finish(state) do
    state = if IO.iodata_length(state.rest) > 0, do: feed(state, "\n"), else: state
    entries = state.order |> Enum.reverse() |> Enum.map(&state.entries[&1])

    %{
      format: state.format,
      entries: entries,
      title: state.ai_title || state.prompt,
      counts: counts(entries),
      lines: state.line,
      left_out: state.left_out
    }
  end

  @doc """
  The line where each checkpoint of the session starts, as `{id, line}`. The checkpoints have
  `id`, `start`, and `time`, the oldest first.

  The start is where the checkpoint before it ended. So without a good start, it is the first
  entry after the time of that checkpoint.
  """
  def positions(transcript, checkpoints) do
    {positions, _} =
      Enum.map_reduce(checkpoints, {0, nil}, fn checkpoint, {least, before} ->
        line = max(start(transcript, checkpoint.start, before), least)
        {{checkpoint.id, line}, {line, checkpoint.time}}
      end)

    positions
  end

  # The start counts the lines of the full transcript, so it says nothing about the compact one.
  defp start(%{format: :full, lines: lines}, start, _before)
       when is_integer(start) and start <= lines,
       do: start

  defp start(_transcript, _start, nil), do: 0

  defp start(transcript, _start, before) do
    Enum.find_value(transcript.entries, transcript.lines, fn entry ->
      if entry.time && DateTime.after?(entry.time, before), do: entry.line
    end)
  end

  defp line(state, text, place) do
    # The error of Jason has the text of the line, so it stays here. A copy of each string
    # lets the memory of the line go.
    case text =~ ~r/\A\s*\z/ || Jason.decode(text, strings: :copy) do
      true -> state
      {:ok, %{"type" => type} = record} when is_binary(type) -> record(state, type, record, place)
      _ -> left_out(state, :broken)
    end
  end

  # Old versions of Claude Code wrote the work of a subagent between the lines of the session.
  defp record(%{subagent?: false} = state, _type, %{"isSidechain" => true}, _place),
    do: left_out(state, :sidechain)

  defp record(state, "ai-title", %{"aiTitle" => title}, _place) when is_binary(title),
    do: %{state | ai_title: Rules.title(title) || state.ai_title}

  # A person can write while the agent works. This prompt has no user record.
  defp record(
         state,
         "attachment",
         %{"attachment" => %{"type" => "queued_command"} = queued} = record,
         place
       ),
       do: message(state, queued, blocks(queued["prompt"]), time(record), place)

  defp record(state, "user", record, place),
    do: message(state, record, blocks(record), time(record), place)

  defp record(state, "assistant", record, place) do
    case blocks(record) do
      nil -> left_out(state, :unknown)
      blocks -> response(state, message_id(record), blocks, time(record), place)
    end
  end

  defp record(state, type, _record, _place),
    do: if(Rules.quiet?(type), do: state, else: left_out(state, :unknown))

  defp message(state, _record, nil, _time, _place), do: left_out(state, :unknown)

  defp message(state, record, blocks, time, place) do
    {results, blocks} = Enum.split_with(blocks, &(&1["type"] == "tool_result"))
    state = Enum.reduce(results, state, &result(&2, &1["tool_use_id"], place))

    if blocks == [] do
      state
    else
      text = text(blocks)
      kind = Rules.message(record, text)
      state = add(state, {:line, state.line}, %{kind: kind, id: nil, time: time, places: [place]})
      if kind == :prompt and !state.prompt, do: %{state | prompt: Rules.title(text)}, else: state
    end
  end

  # One response has a line for each of its blocks, all with the same ID.
  defp response(state, id, blocks, time, place) do
    key = if id, do: {:response, id}, else: {:line, state.line}
    text? = String.trim(text(blocks)) != ""
    thinking? = String.trim(thinking(blocks)) != ""

    state =
      add(state, key, %{
        kind: :response,
        id: id,
        time: time,
        places: [],
        text?: false,
        thinking?: false
      })

    state =
      update_in(state.entries[key], fn entry ->
        %{
          entry
          | places: entry.places ++ [place],
            text?: entry.text? or text?,
            thinking?: entry.thinking? or thinking?
        }
      end)

    for(%{"type" => "tool_use"} = call <- blocks, do: call)
    |> Enum.with_index()
    |> Enum.reduce(state, &call(&2, &1, time, place))
  end

  defp call(state, {%{"name" => name} = call, index}, time, place) when is_binary(name) do
    id = if is_binary(call["id"]), do: call["id"]
    group = Rules.group(name)

    entry = %{
      kind: if(group == :subagent, do: :subagent, else: :tool),
      id: id,
      time: time,
      places: [place],
      tool: name,
      group: group,
      entire?: Rules.entire?(name, call["input"]),
      result: if(is_map_key(call, "result"), do: place)
    }

    add(state, if(id, do: {:call, id}, else: {:call, state.line, index}), entry)
  end

  defp call(state, _broken, _time, _place), do: state

  defp result(state, id, place) do
    case state.entries do
      %{{:call, ^id} => entry} -> put_in(state.entries[{:call, id}], %{entry | result: place})
      _ -> state
    end
  end

  defp add(state, key, _entry) when is_map_key(state.entries, key), do: state

  defp add(state, key, entry) do
    entry = Map.put(entry, :line, state.line)
    %{state | order: [key | state.order], entries: Map.put(state.entries, key, entry)}
  end

  defp left_out(state, kind), do: update_in(state.left_out[kind], &(&1 + 1))

  defp counts(entries) do
    kinds = Enum.frequencies_by(entries, & &1.kind)
    tools = Enum.filter(entries, &(&1.kind == :tool))
    groups = Enum.frequencies_by(tools, & &1.group)

    %{
      prompts: kinds[:prompt] || 0,
      runtime: kinds[:runtime] || 0,
      responses: kinds[:response] || 0,
      steps: Enum.count(entries, &step?/1),
      subagents: kinds[:subagent] || 0,
      tools: length(tools),
      groups: Map.new(@groups, &{&1, groups[&1] || 0}),
      entire: Enum.count(tools, & &1.entire?)
    }
  end

  @doc "True for a response that has thinking to read, or that has no text."
  def step?(%{kind: :response} = entry), do: entry.thinking? or not entry.text?
  def step?(_entry), do: false

  # The text

  @doc """
  The text of an entry, from the raw text that `pieces/4` gave:

  - for a message: `text` and `images`, their number
  - for a response: also `thinking`
  - for a call: `input`, `result` with `text` and `images` or nil, and `error?`
  """
  def content(raw, format, %{kind: kind} = entry) when kind in [:tool, :subagent] do
    [place] = entry.places

    call =
      raw
      |> at(place)
      |> blocks()
      |> Enum.find(&(&1["type"] == "tool_use" and &1["id"] == entry.id))

    {result, error?} = if entry.result, do: output(raw, format, entry, call), else: {nil, false}
    %{input: call["input"], result: result, error?: error?}
  end

  def content(raw, _format, entry) do
    blocks = Enum.flat_map(entry.places, &(raw |> at(&1) |> blocks()))
    content = %{text: text(blocks), images: images(blocks)}
    if entry.kind == :response, do: Map.put(content, :thinking, thinking(blocks)), else: content
  end

  defp output(_raw, :compact, _entry, %{"result" => result}) do
    result = if is_map(result), do: result, else: %{"output" => result}
    blocks = blocks(result["output"]) || []
    {%{text: text(blocks), images: images(blocks)}, result["status"] == "error"}
  end

  defp output(raw, :full, entry, _call) do
    result = raw |> at(entry.result) |> blocks() |> Enum.find(&(&1["tool_use_id"] == entry.id))
    blocks = blocks(result["content"]) || []
    {%{text: text(blocks), images: images(blocks)}, result["is_error"] == true}
  end

  defp at(raw, {offset, size}) do
    # Not `decode!`: its error would put the text of the line in the log.
    case Jason.decode(binary_part(raw, offset, size)) do
      {:ok, %{"attachment" => %{"prompt" => prompt}}} -> prompt
      {:ok, record} -> record
      {:error, _} -> raise ArgumentError, "the place is not a line of this transcript"
    end
  end

  # A content is a text or a list of blocks. The compact format has it at the top of the record,
  # and its texts have no type there.
  defp blocks(%{"message" => %{"content" => content}}), do: blocks(content)
  defp blocks(%{"message" => _}), do: nil
  defp blocks(%{"content" => content}), do: blocks(content)
  defp blocks(text) when is_binary(text), do: [%{"type" => "text", "text" => text}]
  defp blocks(blocks) when is_list(blocks), do: Enum.filter(blocks, &is_map/1)
  defp blocks(_other), do: nil

  defp text(blocks), do: join(blocks, "text", [nil, "text"])
  defp thinking(blocks), do: join(blocks, "thinking", ["thinking"])

  defp join(blocks, field, types) do
    for(%{^field => <<_, _::binary>> = text} = block <- blocks, block["type"] in types, do: text)
    |> Enum.join("\n\n")
  end

  defp images(blocks), do: Enum.count(blocks, &(&1["type"] == "image"))

  defp message_id(%{"message" => %{"id" => <<_, _::binary>> = id}}), do: id
  defp message_id(%{"id" => <<_, _::binary>> = id}), do: id
  defp message_id(_record), do: nil

  defp time(record) do
    with text when is_binary(text) <- record["timestamp"] || record["ts"],
         {:ok, time, _offset} <- DateTime.from_iso8601(text),
         do: time,
         else: (_ -> nil)
  end
end
