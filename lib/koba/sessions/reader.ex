defmodule Koba.Sessions.Reader do
  @moduledoc """
  One open session. It has the raw text of the transcript in memory, and gives the entries that a
  page shows. It ends five minutes after the last page, or at once when another session needs its
  place. See decision 16 in `docs/specs/k26-sessions.md`.

  An item is an entry of `Koba.Sessions.Transcript` or a checkpoint, with its number `n`, and with
  the text that the page shows. A text here has at most 64 KB, and `cut?` says that there is more.
  """
  use GenServer, restart: :temporary

  require Logger

  alias Koba.Sessions
  alias Koba.Sessions.{Filters, Rules, Transcript}

  @page 50
  @text 65_536
  @rest :timer.minutes(5)
  # A page with large results can need more than the usual five seconds.
  @wait 30_000
  # The fields of a tool that say what the call does.
  @about ~w(file_path notebook_path command pattern skill description url query prompt)

  def start_link(options),
    do: GenServer.start_link(__MODULE__, options[:session], name: options[:name])

  @doc "The calling process shows this session. It gets `{:reader, pid, result}`."
  def join(reader), do: GenServer.cast(reader, {:join, self()})

  @doc "The calling process does not show this session now."
  def leave(reader), do: GenServer.cast(reader, {:leave, self()})

  @doc "True when a page had this session open, and no page shows it now."
  def unused?(reader), do: ask(reader, :unused?) == true

  @doc """
  At most #{@page} items that the selection `names` shows: from the number `n` with `{:from, n}`,
  or the last ones before it with `{:before, n}`. Also the count of the items `earlier` and
  `later`. With `open?`, the tool calls have their content.
  """
  def page(reader, names, place, open? \\ false), do: ask(reader, {:page, names, place, open?})

  @doc "One item. With `open?`, a call has its `input` and its `result`."
  def item(reader, n, open?), do: ask(reader, {:item, n, open?})

  @doc """
  A page of the items of a subagent, from the call with the number `n`. The calls with a number in
  `open` have their content. It reads Git in the calling process, so the session does not wait.
  """
  def subagent(reader, n, place, open) do
    with {:ok, %{folder: folder, commits: commits, call: call}} <- ask(reader, {:subagent, n}),
         {:ok, {format, objects}} <- Transcript.subagent(folder, commits, call),
         {:ok, {raw, transcript}} <- read(folder, format, objects, subagent: true) do
      items = number(transcript.entries)
      page = cut_page(items, place)
      {:ok, %{page | items: Enum.map(page.items, &view(&1, raw, format, &1.n in open))}}
    end
  end

  # The process can end between two calls of a page.
  defp ask(reader, message) do
    GenServer.call(reader, message, @wait)
  catch
    :exit, _reason -> {:error, :closed}
  end

  # The process

  @impl true
  def init(session) do
    # The read has its own process, so that its memory goes away, and this one can answer.
    task = Task.async(fn -> safe(fn -> load(session) end) end)
    # The page can be gone before it joins.
    Process.send_after(self(), :rest, @rest)
    {:ok, %{task: task.ref, result: nil, data: nil, pages: %{}, timer: nil}}
  end

  @impl true
  def handle_cast({:join, page}, state) do
    if state.result, do: send(page, {:reader, self(), state.result.()})
    if state.timer, do: Process.cancel_timer(state.timer)
    pages = Map.put_new_lazy(state.pages, page, fn -> Process.monitor(page) end)
    {:noreply, %{state | pages: pages, timer: nil}}
  end

  def handle_cast({:leave, page}, state) do
    if monitor = state.pages[page], do: Process.demonitor(monitor, [:flush])
    {:noreply, left(state, page)}
  end

  def handle_cast(_unknown, state), do: {:noreply, state}

  @impl true
  def handle_info({ref, result}, %{task: ref} = state) do
    Process.demonitor(ref, [:flush])

    {result, data} =
      case result do
        {:ok, about, data} -> {{:ok, about}, data}
        error -> {error, nil}
      end

    for {page, _} <- state.pages, do: send(page, {:reader, self(), result})
    # A stack trace can show a value of the state, but not the values in a function.
    state = %{state | task: nil, result: fn -> result end, data: data && fn -> data end}
    # The next look reads again, because a missing object can come.
    if data, do: {:noreply, state}, else: {:stop, :normal, state}
  end

  def handle_info({:DOWN, _ref, :process, page, _reason}, state),
    do: {:noreply, left(state, page)}

  def handle_info(:rest, state) when state.pages == %{}, do: {:stop, :normal, state}
  # A page came after the timer had sent its message.
  def handle_info(_message, state), do: {:noreply, state}

  defp left(state, page) do
    pages = Map.delete(state.pages, page)

    if pages == %{} do
      if state.timer, do: Process.cancel_timer(state.timer)
      rest = Application.get_env(:koba, :reader_rest, @rest)
      %{state | pages: pages, timer: Process.send_after(self(), :rest, rest)}
    else
      %{state | pages: pages}
    end
  end

  @impl true
  # A reader without a timer waits for its first page.
  def handle_call(:unused?, _from, state),
    do: {:reply, state.pages == %{} and state.timer != nil, state}

  def handle_call(_message, _from, %{data: nil} = state), do: {:reply, {:error, :closed}, state}

  def handle_call(message, _from, state),
    do: {:reply, safe(fn -> answer(message, state.data.()) end), state}

  defp answer({:page, names, place, open?}, data) do
    page = data.items |> Enum.filter(&Filters.shows?(names, &1)) |> cut_page(place)
    items = Enum.map(page.items, &view(&1, data.raw, data.format, open? and &1.kind == :tool))
    {:ok, %{page | items: items}}
  end

  defp answer({:item, n, open?}, data) do
    case Enum.find(data.items, &(&1.n == n)) do
      nil -> {:error, :absent}
      item -> {:ok, view(item, data.raw, data.format, open?)}
    end
  end

  defp answer({:subagent, n}, data) do
    case Enum.find(data.items, &(&1.n == n)) do
      %{kind: :subagent, id: "" <> call} ->
        {:ok, %{folder: data.folder, commits: data.commits, call: call}}

      _ ->
        {:error, :absent}
    end
  end

  # A crash report shows the state and the last message.
  @impl true
  def format_status(status) do
    Map.new(status, fn
      {key, _value} when key in [:state, :message, :log] -> {key, :hidden}
      other -> other
    end)
  end

  # The read

  defp load(session) do
    folder = Sessions.folder(session)

    with {:ok, {format, objects}} <- Sessions.source(session, folder),
         {:ok, {raw, transcript}} <- read(folder, format, objects, []) do
      checkpoints = Sessions.checkpoints(session)

      lines =
        checkpoints
        |> Enum.map(&%{id: &1.checkpoint, start: &1.start, time: &1.time})
        |> then(&Transcript.positions(transcript, &1))

      marks =
        for {{checkpoint, {_id, line}}, order} <- Enum.with_index(Enum.zip(checkpoints, lines), 1),
            do: Map.merge(checkpoint, %{kind: :checkpoint, line: line, order: order})

      # The mark comes before the entry of the same line. The sort keeps the order of the calls.
      items = number(Enum.sort_by(marks ++ transcript.entries, & &1.line))

      about = %{
        format: format,
        counts: Filters.counts(transcript.counts, length(marks)),
        tools: transcript.counts.tools,
        total: length(items),
        left_out: transcript.left_out,
        checkpoints: Enum.filter(items, &(&1.kind == :checkpoint))
      }

      commits = checkpoints |> Enum.reverse() |> Enum.map(& &1.sha)
      {:ok, about, %{raw: raw, format: format, items: items, folder: folder, commits: commits}}
    end
  end

  defp read(folder, format, objects, options) do
    add = fn piece, {raw, state} -> {[raw | piece], Transcript.feed(state, piece)} end

    with {:ok, {raw, state}} <-
           Transcript.read(folder, objects, {[], Transcript.new(format, options)}, add),
         do: {:ok, {IO.iodata_to_binary(raw), Transcript.finish(state)}}
  end

  # An error can have private text, so only its kind gets out.
  defp safe(work) do
    work.()
  rescue
    error ->
      Logger.warning("a read of an agent session failed: #{inspect(error.__struct__)}")
      {:error, :failed}
  catch
    kind, _reason ->
      Logger.warning("a read of an agent session failed: #{kind}")
      {:error, :failed}
  end

  # The items

  defp number(entries),
    do: entries |> Enum.with_index() |> Enum.map(fn {entry, n} -> Map.put(entry, :n, n) end)

  defp cut_page(items, place) do
    {before, rest} = Enum.split_while(items, &(&1.n < elem(place, 1)))

    {earlier, items, later} =
      case place do
        {:from, _} ->
          {items, later} = Enum.split(rest, @page)
          {before, items, later}

        {:before, _} ->
          {earlier, items} = Enum.split(before, -@page)
          {earlier, items, rest}
      end

    %{items: items, earlier: length(earlier), later: length(later)}
  end

  defp view(%{kind: :checkpoint} = item, _raw, _format, _open?), do: item

  defp view(%{kind: kind} = item, raw, format, open?) when kind in [:tool, :subagent] do
    # The result can be large, and a closed call does not show it.
    content = Transcript.content(raw, format, if(open?, do: item, else: %{item | result: nil}))
    base = Map.take(item, [:n, :kind, :time, :tool])

    call = %{about: about(content.input), open?: open?, input: nil, result: nil, error?: false}

    if open? do
      result = content.result && Map.merge(content.result, cut(content.result.text))
      call = %{call | input: cut(input(content.input)), result: result, error?: content.error?}
      Map.merge(base, call)
    else
      Map.merge(base, call)
    end
  end

  defp view(item, raw, format, _open?) do
    content = Transcript.content(raw, format, item)

    item
    |> Map.take([:n, :kind, :time])
    |> Map.merge(cut(content.text))
    |> Map.merge(%{images: content.images, thinking: cut(content[:thinking] || "")})
  end

  # A part of the raw text would keep all of it in the memory of the page, so this copies.
  defp cut(text) when byte_size(text) <= @text, do: %{text: :binary.copy(text), cut?: false}

  defp cut(text) do
    # The limit can be in the middle of a character.
    text =
      case :unicode.characters_to_binary(binary_part(text, 0, @text)) do
        {_, good, _} -> good
        good -> good
      end

    %{text: :binary.copy(text), cut?: true}
  end

  defp about(%{} = input) do
    Enum.find_value(@about, fn field ->
      with <<_, _::binary>> = text <- input[field],
           do: text |> String.slice(0, 500) |> Rules.title(),
           else: (_ -> nil)
    end)
  end

  defp about(_input), do: nil

  # A JSON text has no line breaks, so a command or a changed file would be hard to read.
  defp input(%{} = input) do
    Enum.map_join(input, "\n", fn {name, value} ->
      value = if is_binary(value), do: value, else: Jason.encode!(value, pretty: true)
      if value =~ "\n", do: "#{name}:\n#{value}\n", else: "#{name}: #{value}"
    end)
  end

  defp input(nil), do: ""
  defp input(input), do: Jason.encode!(input, pretty: true)
end
