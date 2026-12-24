defmodule Koba.GitFixture do
  @moduledoc "Makes real Git repositories in a temporary folder."

  def git!(directory, arguments) do
    identity = ~w(-c user.name=Test -c user.email=test@example.test -c commit.gpgsign=false
      -c init.defaultBranch=main -c protocol.file.allow=always -c core.hooksPath=/dev/null)

    {output, 0} =
      System.cmd("git", ["-C", directory | identity] ++ arguments, stderr_to_stdout: true)

    String.trim(output)
  end

  def repository!(path, remote) do
    File.mkdir_p!(path)
    git!(path, ["init", "-q"])
    git!(path, ["remote", "add", "origin", remote])
    commit!(path, "first")
    path
  end

  def commit!(path, message) do
    File.write!(Path.join(path, "file.txt"), message)
    git!(path, ["add", "file.txt"])
    git!(path, ["commit", "-q", "-m", message])
  end
end
