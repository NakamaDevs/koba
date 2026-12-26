defmodule Koba.Model do
  @moduledoc """
  Runs a model for a plan or a report: headless, or in a Rex session of this computer when
  Rex is the default place. See `docs/specs/k20-models-in-rex.md`.
  """

  alias Koba.{Command, Work}
  alias Koba.Work.Rex

  # Milliseconds between two looks at the answer, and between two questions to Rex.
  {look, ask} = Application.compile_env(:koba, :model_look, {500, 15_000})
  @look look
  @ask ask
  # The program in the session has the limit. This is for a program that does not answer.
  @grace :timer.seconds(30)
  @stream ["stream-json", "--verbose", "--include-partial-messages"]

  @doc """
  Gives the output and the exit status, as `Koba.Command.run/2`, or an error with a text for
  the owner. The output in Rex is only the result line, or the text of an error.

  The name is the one of the session. Options: `:cd`, `:timeout` in seconds, and `:env`, which
  is only for headless.
  """
  def run(name, command, input, options \\ []) do
    options = Keyword.put_new(options, :timeout, 60)

    if Work.setting().place == "rex",
      do: in_rex(name, command, input, options),
      else: headless(command, input, options)
  end

  @doc "The same without Rex and without the database, for a command of the terminal."
  def headless(command, input, options) do
    # Two servers of Koba can count to the same number.
    name = "koba-model-#{System.pid()}-#{System.unique_integer([:positive])}"
    folder = Path.join(System.tmp_dir!(), name)
    private!(folder)
    file = Path.join(folder, "input.txt")

    try do
      File.write!(file, input)
      Command.run(command, options |> Keyword.put_new(:cd, folder) |> Keyword.put(:input, file))
    after
      File.rm_rf!(folder)
    end
  end

  # A stop of a review kills the caller, so another process closes the session.
  defp in_rex(name, command, input, options) do
    caller = self()
    ref = make_ref()

    {:ok, worker} =
      Task.Supervisor.start_child(Koba.Work.Programs, fn ->
        work(caller, ref, name, command, input, options)
      end)

    monitor = Process.monitor(worker)

    receive do
      {^ref, result} ->
        Process.demonitor(monitor, [:flush])
        result

      {:DOWN, ^monitor, _, _, _} ->
        {:error, "Koba had an error with the Rex session"}
    end
  end

  defp work(caller, ref, name, command, input, options) do
    monitor = Process.monitor(caller)
    unique = System.unique_integer([:positive])
    folder = Path.join(folder(), "#{owner(System.pid())}.#{unique}")
    private!(folder)

    try do
      request(folder, name, command, input, options)

      case Rex.new(nil, name, ["perl", program(), folder]) do
        {:ok, session, block} ->
          File.write!(Path.join(folder, "session"), "#{session}\n#{block}")
          run = %{server: nil, session: session, block: block}
          limit = now() + :timer.seconds(options[:timeout]) + @grace

          with result when result != :stopped <- wait(folder, run, monitor, limit, now()),
               do: send(caller, {ref, result})

        {:error, message} ->
          send(caller, {ref, {:error, "Rex could not open a session: #{message}"}})
      end
    after
      close(folder)
    end
  end

  @doc false
  def request(folder, name, command, input, options) do
    request = %{
      name: name,
      command: stream(command),
      cd: options[:cd] || folder,
      limit: options[:timeout] || 60,
      keep: Command.kept(),
      koba: options[:koba] || String.to_integer(System.pid())
    }

    File.write!(Path.join(folder, "input.txt"), input)
    File.write!(Path.join(folder, "request.json"), Jason.encode!(request))
  end

  # The program in the session reads the stream, and gives Koba only the result.
  defp stream(["--output-format", "json" | rest]), do: ["--output-format" | @stream] ++ rest
  defp stream([word | rest]), do: [word | stream(rest)]
  defp stream([]), do: []

  @doc false
  def program, do: Application.app_dir(:koba, "priv/work/session.pl")

  defp wait(folder, run, monitor, limit, asked) do
    receive do
      {:DOWN, ^monitor, _, _, _} -> :stopped
    after
      @look ->
        cond do
          result = result(folder) ->
            result

          now() > limit ->
            {"", 124}

          now() - asked >= @ask ->
            # The program can end between the look and the question.
            if Rex.alive?(run) == :no,
              do:
                result(folder) ||
                  {:error, "The Rex session closed before the model gave its answer"},
              else: wait(folder, run, monitor, limit, now())

          true ->
            wait(folder, run, monitor, limit, asked)
        end
    end
  end

  defp result(folder) do
    with {:ok, status} <- File.read(Path.join(folder, "status")),
         {:ok, output} <- File.read(Path.join(folder, "output")),
         do: {String.replace_invalid(output), String.to_integer(status)},
         else: (_ -> nil)
  end

  # Without its request, the program ends by itself, also when Rex does not answer.
  defp close(folder) do
    for name <- list(folder), name != "session", do: File.rm(Path.join(folder, name))

    closed =
      with {:ok, text} <- File.read(Path.join(folder, "session")),
           [session, block] <- String.split(text, "\n") do
        Rex.close(%{server: nil, session: session, block: block})
      else
        _ -> :ok
      end

    case closed do
      :ok -> File.rm_rf(folder)
      {:error, message} -> if message =~ "not found", do: File.rm_rf(folder)
    end
  end

  @doc """
  Closes the sessions that a Koba left when it ended. Another server of Koba can work on this
  computer, so the folders of a process that still exists stay.
  """
  def recover do
    for name <- list(folder()),
        [owner | _] = String.split(name, "."),
        [pid | _] = String.split(owner, "-"),
        owner != owner(pid),
        do: close(Path.join(folder(), name))

    :ok
  end

  defp list(folder) do
    case File.ls(folder) do
      {:ok, names} -> names
      _ -> []
    end
  end

  @doc false
  # The system gives the number of a process again, so its start is a part of the name.
  def owner(pid) do
    {start, _} =
      Command.run(["ps", "-o", "lstart=", "-p", to_string(pid)],
        env: [{"TZ", "UTC0"}, {"LC_ALL", "C"}]
      )

    "#{pid}-#{String.replace(start, ~r/[^A-Za-z0-9]/, "")}"
  end

  @doc ~s(A short and safe name for a session, for example "plan-koba".)
  def name(prefix, text) do
    text =
      (text || "")
      |> String.normalize(:nfd)
      |> String.replace(~r/\p{Mn}/u, "")
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.slice(0, 40)
      |> String.trim("-")

    if text == "", do: prefix, else: "#{prefix}-#{text}"
  end

  defp folder, do: Path.join(Work.home(), ".koba/models")

  defp private!(folder) do
    File.mkdir_p!(folder)
    File.chmod!(folder, 0o700)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
