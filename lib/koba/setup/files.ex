defmodule Koba.Setup.Files do
  @moduledoc """
  Reads the files that say how a repository works: the paths of the owner, and then the files
  that Koba knows. See decisions 2 and 14 of `docs/specs/k22-repository-setup.md`.
  """

  @known [".nakama/repository.toml", ".branch-policy"]
  @longest 100_000

  @keys %{
    "team" => ~w(team linear_team linear_team_key),
    "project" => ~w(project linear_project_name),
    "project_id" => ~w(project_id linear_project_id),
    "default_branch" => ~w(default_branch),
    "branch_names" => ~w(branch_names),
    "worktrees" => ~w(worktrees)
  }

  @doc "The first value of each key, with the path of its file: `%{\"team\" => {\"APP\", path}}`."
  def read(nil, _sources), do: %{}

  def read(directory, sources) do
    for path <- Enum.uniq(sources ++ @known),
        {:ok, text} <- [text(directory, path)],
        {key, names} <- @keys,
        value = value(text, names),
        reduce: %{} do
      found -> Map.put_new(found, key, {value, path})
    end
  end

  @doc "The text of a file in the repository. A link must not go outside."
  def text(directory, path) do
    with {:ok, safe} <- Path.safe_relative(path, directory),
         file = Path.join(directory, safe),
         {:ok, %{type: :regular, size: size}} when size <= @longest <- File.stat(file),
         {:ok, text} <- File.read(file),
         true <- String.valid?(text) do
      {:ok, text}
    else
      :error -> {:error, "#{path} is not in the repository"}
      {:ok, %{type: :regular}} -> {:error, "#{path} has more than 100 KB"}
      {:ok, _} -> {:error, "#{path} is not a file"}
      false -> {:error, "#{path} is not a text file"}
      {:error, reason} -> {:error, "#{path}: #{:file.format_error(reason)}"}
    end
  end

  # TOML, YAML, JSON, and KEY=value have a line for a value, so one pattern reads all four.
  defp value(text, names) do
    pattern =
      ~r/^[ \t{]*"?(?:#{Enum.join(names, "|")})"?[ \t]*[:=][ \t]*(?:"([^"\n]*)"|'([^'\n]*)'|([^\s"'#\[{][^#\n]*?))[ \t]*[,}]*[ \t]*(?:#.*)?\r?$/im

    with [_ | groups] <- Regex.run(pattern, text),
         value when value != "" <- groups |> List.last() |> String.trim(),
         do: value,
         else: (_ -> nil)
  end
end
