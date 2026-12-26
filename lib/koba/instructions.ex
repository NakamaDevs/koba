defmodule Koba.Instructions do
  @moduledoc """
  The instructions that a repository keeps in `.koba/`, for all its work or for one part. See
  `docs/specs/k19-instruction-files.md`.

  Koba reads the default branch of the server, as the clone on this computer knows it.
  """

  alias Koba.{Command, Work, Workspace}

  @limit 4_000
  @ignored ~w(deps node_modules .worktrees .koba)

  @type file :: %{path: String.t(), text: String.t(), program: String.t() | nil}
  @type part :: %{
          name: String.t(),
          spec: file() | nil,
          plan: file() | nil,
          steps: %{(1..20) => file()}
        }

  @doc """
  The parent, and the children in the order of their names. Without a clone, `note` says why
  there are no files. A file that Koba cannot use is an error.
  """
  @spec read(String.t()) ::
          {:ok, %{parent: part() | nil, children: [part()], note: String.t() | nil}}
          | {:error, String.t()}
  def read(repository) do
    with {:ok, folder} <- Work.folder(repository),
         ref = "refs/remotes/origin/#{Workspace.default_branch(repository, folder)}",
         {_, 0} <- git(folder, ["rev-parse", "--verify", "--quiet", ref <> "^{commit}"]) do
      with {:ok, paths} <- paths(folder, ref),
           {:ok, files} <- files(folder, ref, paths) do
        parts = parts(files)
        {parent, children} = Enum.split_with(parts, &(&1.name == ""))
        {:ok, %{parent: List.first(parent), children: children, note: nil}}
      end
    else
      {:error, reason} -> none(reason)
      {_, _status} -> none("The clone has no default branch of the server")
    end
  end

  defp none(note), do: {:ok, %{parent: nil, children: [], note: note}}

  @doc "The children with these names. A name comes from a ticket, so it can be wrong."
  def parts(children, names), do: Enum.filter(children, &(&1.name in names))

  @doc "The files for a spec and for a plan: first of the parent, and then of each child."
  def rules(%{parent: parent, children: children}) do
    for part <- List.wrap(parent) ++ children,
        kind <- [:spec, :plan],
        file = part[kind],
        do: %{part: part.name, kind: kind, path: file.path, text: file.text}
  end

  @doc "The path of the file for a step, in the repository or in a part."
  def path(number), do: ".koba/steps/#{number |> to_string() |> String.pad_leading(2, "0")}.md"

  # `git grep` leaves out links, binary files, and empty files. Status 1 means no files.
  defp paths(folder, ref) do
    patterns = [":(glob)**/.koba/*.md", ":(glob)**/.koba/steps/*.md"]

    case git(folder, ["grep", "--no-color", "-I", "-l", "-z", "-e", "", ref, "--" | patterns]) do
      {text, 0} ->
        {:ok,
         for(
           name <- String.split(text, "\0", trim: true),
           path = String.replace_prefix(name, ref <> ":", ""),
           {part, kind} <- [place(path)],
           do: {part, kind, path}
         )}

      {_, 1} ->
        {:ok, []}

      _ ->
        {:error, "Koba could not look for the instructions of the repository"}
    end
  end

  # The part and the kind of a file, or nil for another name.
  defp place(path) do
    {part, rest} = path |> String.split("/") |> Enum.split_while(&(&1 != ".koba"))

    kind =
      case rest do
        [".koba", "spec.md"] -> :spec
        [".koba", "plan.md"] -> :plan
        [".koba", "steps", <<number::binary-size(2), ".md">>] -> step(number)
        _ -> nil
      end

    if kind && not Enum.any?(part, &(&1 in @ignored)), do: {Enum.join(part, "/"), kind}
  end

  defp step(number), do: Enum.find(1..20, &(path(&1) == ".koba/steps/#{number}.md"))

  defp files(folder, ref, paths) do
    paths
    |> Task.async_stream(
      fn {part, kind, path} -> {part, kind, path, git(folder, ["show", "#{ref}:#{path}"])} end,
      max_concurrency: 4,
      timeout: :infinity
    )
    |> Enum.reduce_while({:ok, []}, fn
      {:ok, {_, _, path, {text, 0}}}, _files when byte_size(text) > @limit ->
        {:halt, {:error, "#{path} is too long. The limit is 4,000 bytes."}}

      {:ok, {part, kind, path, {text, 0}}}, {:ok, files} ->
        case program(kind, String.trim(text)) do
          {"", _text} ->
            {:halt, {:error, "#{path} names no program after `Program:`"}}

          {nil, text} ->
            {:cont, {:ok, [{part, kind, %{path: path, text: text, program: nil}} | files]}}

          {program, text} ->
            case minutes(text) do
              {:ok, limit, text} ->
                file = %{path: path, text: text, program: program}
                file = if limit, do: Map.put(file, :limit, limit * 60), else: file
                {:cont, {:ok, [{part, kind, file} | files]}}

              :error ->
                text = "#{path} needs a number of minutes from 1 to 1440 after `Limit:`"
                {:halt, {:error, text}}
            end
        end

      {:ok, {_, _, path, _}}, _files ->
        {:halt, {:error, "Koba could not read #{path}"}}
    end)
  end

  # The first line of a step file can name the program that does the step.
  defp program(kind, "Program:" <> rest) when is_integer(kind) do
    [program | text] = String.split(rest, "\n", parts: 2)
    {String.trim(program), text |> Enum.join() |> String.trim()}
  end

  defp program(_kind, text), do: {nil, text}

  # The line after the program can give it more time, for example `Limit: 120 minutes`.
  defp minutes("Limit:" <> rest) do
    [limit | text] = String.split(rest, "\n", parts: 2)

    with [_, number] <- Regex.run(~r/\A\s*(\d{1,4})(?: minutes)?\s*\z/, limit),
         number when number in 1..1440 <- String.to_integer(number) do
      {:ok, number, text |> Enum.join() |> String.trim()}
    else
      _ -> :error
    end
  end

  defp minutes(text), do: {:ok, nil, text}

  defp parts(files) do
    files
    |> Enum.reject(fn {_, _, file} -> file.text == "" and file.program == nil end)
    |> Enum.group_by(&elem(&1, 0), &{elem(&1, 1), elem(&1, 2)})
    |> Enum.sort()
    |> Enum.map(fn {name, files} ->
      {steps, others} = Enum.split_with(files, fn {kind, _} -> is_integer(kind) end)
      %{name: name, spec: others[:spec], plan: others[:plan], steps: Map.new(steps)}
    end)
  end

  defp git(folder, arguments),
    do: Command.run(["git", "--no-optional-locks", "-C", folder | arguments])
end
