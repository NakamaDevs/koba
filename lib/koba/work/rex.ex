defmodule Koba.Work.Rex do
  @moduledoc """
  The Rex servers that this computer knows, and the sessions of the agents.

  A server is the label from `rex hosts`. Nil is the server of this computer.
  """

  alias Koba.Command

  @doc "The server of this computer, and then the other ones, with their state."
  def servers do
    [local(), hosts()]
    |> Enum.map(&Task.async/1)
    |> Task.await_many(60_000)
    |> List.flatten()
  end

  defp local do
    fn ->
      case run(["server", "status", "--autostart=false"], nil) do
        {:ok, text} ->
          [
            %{
              label: nil,
              reachable?: true,
              address: match(text, ~r{^\s*https: (https://\S+)}m),
              detail: nil
            }
          ]

        {:error, message} ->
          [%{label: nil, reachable?: false, address: nil, detail: message}]
      end
    end
  end

  defp hosts do
    fn ->
      with {:ok, text} <- run(["hosts", "check", "--json"], nil),
           {:ok, %{"hosts" => hosts}} <- decode(text) do
        for host <- hosts do
          %{
            label: host["label"],
            reachable?: host["status"] == "reachable",
            address: host["endpoint"],
            detail: host["status"]
          }
        end
      else
        _ -> []
      end
    end
  end

  @doc "Starts the server of this computer, and puts it on the tailnet. The text can have a sign-in link."
  def start_server do
    with {:ok, _} <- run(["server", "start"], nil), do: run(["server", "tailscale", "on"], nil)
  end

  @doc "Starts a program in a new session, in the environment of the owner's shell."
  def new(server, label, command) do
    # A second server of Koba, for a test, must not look like the real one in Rex.
    label = Application.get_env(:koba, :session_prefix, "") <> label

    with {:ok, text} <- run(["new", label, "--interactive", "--json", "--" | command], server),
         {:ok,
          %{"session_id" => session, "initial_windows" => [%{"block_ids" => [block | _]} | _]}} <-
           decode(text) do
      {:ok, session, block}
    else
      {:error, %Jason.DecodeError{}} -> {:error, "Rex gave an answer that Koba does not know"}
      {:ok, _} -> {:error, "Rex gave an answer that Koba does not know"}
      error -> error
    end
  end

  @doc """
  Starts a program in a new tab of the session of the ticket, and does not move the focus of the
  owner. Without a session, or when the owner closed it, this makes one. The tab stays after its
  program.
  """
  def tab(run, label, tab, command) do
    words = ["--keep-open", "--interactive", "--json", "--" | command]

    with "" <> session <- run.session,
         {:ok, text} <-
           run(["window", "new", "-s", session, tab, "--focus=false" | words], run.server),
         {:ok, %{"window_id" => window, "block_ids" => [block | _]}} <- decode(text) do
      {:ok, session, window, block}
    else
      nil ->
        session(run, label, tab, words)

      {:error, "" <> message} ->
        if message =~ ~r/session.*not found/,
          do: session(run, label, tab, words),
          else: {:error, message}

      _ ->
        {:error, "Rex gave an answer that Koba does not know"}
    end
  end

  defp session(run, label, tab, words) do
    label = Application.get_env(:koba, :session_prefix, "") <> label

    with {:ok, text} <- run(["new", label, "--window", tab | words], run.server),
         {:ok,
          %{
            "session_id" => session,
            "initial_windows" => [%{"window_id" => window, "block_ids" => [block | _]} | _]
          }} <- decode(text) do
      {:ok, session, window, block}
    else
      {:error, "" <> message} -> {:error, message}
      _ -> {:error, "Rex gave an answer that Koba does not know"}
    end
  end

  @doc "The tab with this name in the session of the ticket, as `{window, block}`, or nil."
  def find_tab(%{session: nil}, _tab), do: nil

  def find_tab(run, tab) do
    with {:ok, text} <- run(["window", "ls", "-s", run.session, "--json"], run.server),
         {:ok, %{"windows" => windows}} <- decode(text),
         %{"window_id" => window, "focused_block_id" => block} <-
           Enum.find(windows, &(&1["label"] == tab)) do
      {window, block}
    else
      _ -> nil
    end
  end

  def send_text(run, text) do
    with {:ok, _} <- run(["send", "-s", run.session, "-b", run.block, "--", text], run.server) do
      # A terminal program needs a moment to take a long text, before the key that sends it.
      Process.sleep(300)
      send_key(run, "enter")
    end
  end

  def send_key(run, key),
    do: ok(run(["send-key", "-s", run.session, "-b", run.block, key], run.server))

  @doc "The last lines of the terminal."
  def screen(run) do
    with {:ok, text} <-
           run(["capture", "-s", run.session, "-b", run.block, "--trim"], run.server) do
      {:ok, text |> String.split("\n") |> Enum.take(-45) |> Enum.join("\n")}
    end
  end

  @doc "`:yes`, `:no`, or `:unknown` when the server does not answer."
  def alive?(run) do
    case state(run) do
      state when state in [:ended, :gone] -> :no
      state -> state
    end
  end

  @doc "The same, but `:ended` when only the program ended, and `:gone` when its tab is closed."
  def state(run) do
    case run(["block", "call", "-s", run.session, "-b", run.block, "process"], run.server) do
      {:ok, text} ->
        case decode(text) do
          {:ok, %{"last_exit" => nil}} -> :yes
          {:ok, %{"last_exit" => _}} -> :ended
          _ -> :unknown
        end

      {:error, message} ->
        if message =~ "not found", do: :gone, else: :unknown
    end
  end

  @doc """
  Ends the program of a tab, and keeps the tab, so that the owner can read it. On another computer
  Koba has only the keys. When they do not help, it closes the tab.
  """
  def finish(run) do
    with nil <- run.server,
         {:ok, text} <- run(["block", "call", "-s", run.session, "-b", run.block, "process"], nil),
         {:ok, %{"last_exit" => nil, "child" => %{"pid" => pid}}} when is_integer(pid) <-
           decode(text) do
      Command.run(["perl", Application.app_dir(:koba, "priv/work/end.pl"), to_string(pid)])
    else
      # The first key stops the work of Claude Code, and the next two end it.
      _ -> for _ <- 1..3, do: with(:ok <- send_key(run, "ctrl+c"), do: Process.sleep(200))
    end

    if ended?(run, 10), do: :ok, else: close(run)
  end

  defp ended?(run, left) do
    cond do
      state(run) in [:ended, :gone] -> true
      left == 0 -> false
      true -> Process.sleep(300) && ended?(run, left - 1)
    end
  end

  @doc "Closes the terminal of the agent, and its session when the owner has nothing else in it."
  def close(run) do
    result = ok(run(["block", "close", "-s", run.session, run.block], run.server))

    with {:ok, text} <- run(["block", "ls", "-s", run.session, "--json"], run.server),
         {:ok, %{"blocks" => []}} <- decode(text),
         do: run(["kill", run.session], run.server)

    result
  end

  @doc "Shows the session in the Rex app of this computer."
  def show(run) do
    with {:ok, text} <- run(["client", "ls", "--json"], run.server),
         {:ok, %{"clients" => clients}} <- decode(text),
         {:ok, app, here?} <- app(clients, run.server),
         {:ok, _} <-
           run(["-C", app, "do", "session.select", "session_id=#{run.session}"], run.server) do
      if here?, do: front()
      :ok
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _ -> {:error, "Rex gave an answer that Koba does not know"}
    end
  end

  # The action of Rex selects the session, but the app stays behind the browser.
  defp front do
    open = Application.get_env(:koba, :open, "open")
    Koba.Command.run([open, "-b", "com.superlogical.rex"], timeout: 5)
  end

  # More than one Rex app can be connected, also from another computer.
  defp app(clients, server) do
    apps =
      clients
      |> Enum.filter(&(&1["info"]["kind"] == "app" and &1["connection_state"] == "connected"))
      |> Enum.sort_by(& &1["connected_at"], :desc)

    # Only a program on the same computer connects through a socket file.
    here = Enum.find(apps, &(server == nil and &1["principal"]["transport"] == "unix"))
    named = Enum.find(apps, &(&1["info"]["label"] == computer_name()))

    case {here || named, apps} do
      {%{"client_id" => id}, _} -> {:ok, id, true}
      {nil, [%{"client_id" => id}]} -> {:ok, id, false}
      {nil, []} -> {:error, "Open the Rex app first. No Rex app is connected to this server."}
      {nil, _} -> {:error, "More than one Rex app is connected, and none is on this computer"}
    end
  end

  defp computer_name do
    case Koba.Command.run(["scutil", "--get", "ComputerName"], timeout: 5) do
      {name, 0} -> String.trim(name)
      _ -> nil
    end
  end

  @doc "The text of a file below the home folder of the server."
  def read(server, path) do
    folder = Path.join(System.tmp_dir!(), "koba-rex-#{System.unique_integer([:positive])}")
    File.mkdir_p!(folder)

    try do
      with {:ok, _} <- run(["cp", ":" <> path, folder <> "/file"], server),
           do: File.read(folder <> "/file")
    after
      File.rm_rf!(folder)
    end
  end

  defp run(arguments, server) do
    program = Application.get_env(:koba, :rex, "rex")
    server = if server, do: ["-S", server], else: []

    case Command.run([program | server] ++ arguments, timeout: 30) do
      {text, 0} -> {:ok, text}
      {text, _} -> {:error, text |> String.trim() |> String.slice(0, 500)}
    end
  end

  defp decode(text) do
    # A warning can be before the JSON.
    text |> String.replace(~r/\A[^{]*/, "") |> Jason.decode()
  end

  defp ok({:ok, _}), do: :ok
  defp ok(error), do: error

  defp match(text, pattern), do: with([_, found] <- Regex.run(pattern, text), do: found)
end
