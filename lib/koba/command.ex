defmodule Koba.Command do
  @moduledoc """
  Runs a program with a time limit and with a short list of variables.

  The program ends when its limit passes, when the process that called it ends, and when
  Koba ends. It gets no key of Koba, because only the variables in `@keep` go to it.
  """

  @keep ~w(HOME USER LOGNAME SHELL PATH LANG LC_ALL TMPDIR TERM)
  @limit 200_000

  @doc """
  Gives the output and the exit status. 124 means that the time limit passed.

  Options: `:cd`, `:timeout` in seconds, `:env` with more variables, and `:input` with the
  path of a file.
  """
  def run([program | arguments], options \\ []) do
    executable = System.find_executable(program)

    if executable do
      port =
        Port.open({:spawn_executable, System.find_executable("perl")}, [
          :binary,
          :exit_status,
          args:
            [
              Application.app_dir(:koba, "priv/run.pl"),
              to_string(options[:timeout] || 60),
              options[:input] || "/dev/null",
              executable
            ] ++ arguments,
          cd: options[:cd] || System.tmp_dir!(),
          env: environment(options[:env] || [])
        ])

      collect(port, "")
    else
      {"#{program} is not installed", 127}
    end
  end

  defp environment(more) do
    more = Map.new(more)

    removed =
      for {name, _} <- System.get_env(), name not in @keep, !is_map_key(more, name) do
        {String.to_charlist(name), false}
      end

    removed ++
      for {name, value} <- more, do: {String.to_charlist(name), String.to_charlist(value)}
  end

  # The end of the output has the result, so a long output loses its start.
  defp collect(port, output) do
    receive do
      {^port, {:data, data}} ->
        output = output <> data
        size = byte_size(output)

        output =
          if size > 2 * @limit,
            do: binary_part(output, size - @limit, @limit),
            else: output

        collect(port, output)

      {^port, {:exit_status, status}} ->
        {String.replace_invalid(output), status}
    end
  end
end
