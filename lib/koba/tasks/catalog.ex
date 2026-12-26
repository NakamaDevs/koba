defmodule Koba.Tasks.Catalog do
  @moduledoc """
  The `mise` tasks of each repository, with their code, as the default branch has them. See
  `docs/specs/k13-repository-tasks.md`.
  """
  use Ecto.Schema

  import Ecto.Query, only: [from: 2]

  alias Koba.{Command, Repo, Workspace}
  alias Koba.Tasks.Checks
  alias Koba.Workspace.Local

  @primary_key {:repository, :string, autogenerate: false}
  schema "repository_tasks" do
    field :commit, :string
    field :committed_at, :string
    field :tasks, {:array, :map}, default: []
    field :error, :string
  end

  # The places where mise looks for tasks.
  @files ~w(mise.toml .mise.toml mise .mise .config/mise.toml .config/mise mise-tasks .mise-tasks)

  @doc "Reads all clones, and forgets the repositories that are gone."
  def observe(clones \\ Workspace.clones()) do
    rows =
      clones
      |> Task.async_stream(fn {repository, folder} -> read(repository, folder) end,
        max_concurrency: 6,
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, row} -> row end)

    for row <- rows,
        do: Repo.insert!(row, on_conflict: :replace_all, conflict_target: :repository)

    names = Enum.map(rows, & &1.repository)
    Repo.delete_all(from c in __MODULE__, where: c.repository not in ^names)

    tasks = rows |> Enum.map(&length(&1.tasks)) |> Enum.sum()

    {:ok,
     "#{tasks} tasks in #{Enum.count(rows, &(&1.tasks != []))} of #{length(rows)} repositories"}
  end

  def all, do: Repo.all(from c in __MODULE__, order_by: fragment("lower(?)", c.repository))

  @doc "The repositories and tasks that have each word, in a name, a description, or the code."
  def search(rows, text) do
    words = text |> String.downcase() |> String.split()

    for row <- rows,
        tasks = Enum.filter(row.tasks, &has?(row, &1, words)),
        tasks != [] or has?(row, %{}, words),
        do: %{row | tasks: tasks}
  end

  defp has?(row, task, words) do
    text =
      String.downcase("#{row.repository} #{task["name"]} #{task["description"]} #{task["code"]}")

    Enum.all?(words, &String.contains?(text, &1))
  end

  defp read(repository, folder) do
    ref = "refs/remotes/origin/#{Local.default(folder)}"
    row = %__MODULE__{repository: repository}

    case git(folder, ["log", "-1", "--format=%h %cs", ref]) do
      {text, 0} ->
        [commit, date] = String.split(text)
        row = %{row | commit: commit, committed_at: date}

        case in_copy(folder, ref) do
          {:ok, tasks} -> %{row | tasks: tasks}
          {:error, message} -> %{row | error: message}
        end

      _ ->
        %{row | error: "The clone has no default branch of GitHub"}
    end
  end

  defp in_copy(folder, ref) do
    {text, _} = git(folder, ["ls-tree", "--name-only", ref, "--" | @files])

    case String.split(text, "\n", trim: true) do
      [] ->
        {:ok, []}

      files ->
        copy = Path.join(System.tmp_dir!(), "koba-catalog-#{System.unique_integer([:positive])}")
        File.mkdir_p!(copy)

        try do
          with {_, 0} <- git(folder, ["archive", "-o", copy <> ".tar", ref, "--" | files]),
               {_, 0} <- Command.run(["tar", "xf", copy <> ".tar", "-C", copy]) do
            tasks(copy)
          else
            {output, _} -> {:error, Checks.short(output)}
          end
        after
          File.rm_rf!(copy)
          File.rm(copy <> ".tar")
        end
    end
  end

  defp git(folder, arguments),
    do: Command.run(["git", "--no-optional-locks", "-C", folder | arguments])

  @doc """
  The tasks that a folder defines itself. A task of a folder above, or of the user, is not
  in the list. It runs none of them.
  """
  def tasks(folder) do
    # The list goes to a file, because a warning of mise can be in the output.
    file = Path.join(System.tmp_dir!(), "koba-tasks-#{System.unique_integer([:positive])}.json")

    try do
      with {_, 0} <-
             Checks.mise(folder, ["sh", "-c", ~s(mise tasks ls --json > "$1"), "sh", file], 120),
           {:ok, text} <- File.read(file),
           {:ok, tasks} <- Jason.decode(text) do
        root = real(folder) <> "/"

        own =
          for task <- tasks, String.starts_with?(real(task["source"]), root), do: task(task, root)

        {:ok, Enum.sort_by(own, & &1["name"])}
      else
        {output, _} when is_binary(output) -> {:error, "mise failed: " <> Checks.short(output)}
        _ -> {:error, "mise gave no list of tasks"}
      end
    after
      File.rm(file)
    end
  end

  defp task(task, root) do
    source = task["source"] |> real() |> String.replace_prefix(root, "")

    %{
      "name" => task["name"],
      "description" => task["description"],
      "source" => source,
      "depends" => Enum.map(task["depends"] || [], &text/1),
      "code" => code(task, root)
    }
  end

  # A task is a list of commands, or a file.
  defp code(%{"file" => file} = task, root) when is_binary(file) do
    path = Path.expand(real(file), root)

    if String.starts_with?(path, root) and File.regular?(path),
      do: path |> File.read!() |> String.replace_invalid(),
      else: commands(task)
  end

  defp code(task, _root), do: commands(task)
  defp commands(task), do: task["run"] |> List.wrap() |> Enum.map_join("\n", &text/1)

  defp text(text) when is_binary(text), do: text
  defp text([name | arguments]), do: Enum.join([name | arguments], " ")
  defp text(%{"task" => name}), do: "mise run #{name}"
  defp text(other), do: Jason.encode!(other)

  # On macOS, /var is a link to /private/var.
  defp real("/private/var/" <> rest), do: "/var/" <> rest
  defp real("/private/tmp/" <> rest), do: "/tmp/" <> rest
  defp real(path), do: path
end
