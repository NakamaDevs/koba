defmodule Koba.ProgramFixture do
  @moduledoc "Runs `priv/work/program.pl` in a real Git repository, with false `mise` and `gh`."

  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [on_exit: 1]
  import Koba.GitFixture, only: [git!: 2]

  @doc "A server, a worktree with a branch, and false `mise` and `gh` programs."
  def context(_ \\ nil) do
    root = Path.join(System.tmp_dir!(), "koba-program-#{System.unique_integer([:positive])}")
    [server, work, bin, run] = for name <- ~w(server.git work bin run), do: Path.join(root, name)
    for folder <- [bin, Path.join(run, "attempt")], do: File.mkdir_p!(folder)
    on_exit(fn -> File.rm_rf(root) end)

    for name <- ~w(program.pl event.pl gate.pl action.sh),
        do: File.cp!("priv/work/#{name}", Path.join(run, name))

    git!(root, ["init", "-q", "--bare", "-b", "main", server])
    git!(root, ["init", "-q", "-b", "main", work])

    for {key, value} <- [
          {"user.name", "Synthetic"},
          {"user.email", "synthetic@example.test"},
          {"commit.gpgsign", "false"},
          {"core.hooksPath", "/dev/null"}
        ],
        do: git!(work, ["config", key, value])

    git!(work, ["remote", "add", "origin", server])
    commit(work, "a.txt", "start\n")
    git!(work, ~w(push -q origin main))
    git!(work, ~w(fetch -q origin))
    git!(work, ~w(switch -q -c feat/GH-7-search))

    # `mise run NAME` fails when the file NAME.fails is in the folder of the test.
    program(bin, "mise", """
    echo "$PWD $*" >> "#{root}/mise.log"
    [ ! -e "#{root}/$2.fails" ]
    """)

    # Each call for the tests takes the next answer, and the last one stays.
    program(bin, "gh", """
    echo "$*" >> "#{root}/gh.log"
    [ ! -e "#{root}/gh.fails" ] || { echo "HTTP 502"; exit 1; }
    case "$*" in *check-runs*) ;; *) exit 0 ;; esac
    for n in 1 2 3; do
      [ -e "#{root}/tests.$n" ] || continue
      cat "#{root}/tests.$n"
      [ ! -e "#{root}/tests.$((n + 1))" ] || rm -f "#{root}/tests.$n"
      exit 0
    done
    """)

    %{root: root, server: server, work: work, bin: bin, run: run}
  end

  def program(bin, name, text) do
    path = Path.join(bin, name)
    File.write!(path, "#!/bin/sh\n" <> text)
    File.chmod!(path, 0o755)
  end

  def commit(work, file, text) do
    write(work, file, text)
    git!(work, ~w(add -A))
    git!(work, ["commit", "-q", "-m", "Change #{file}"])
  end

  def write(folder, file, text) do
    path = Path.join(folder, file)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, text)
  end

  # Another person changes the main branch of the server.
  def other_change(context, file, text) do
    other = Path.join(context.root, "other")
    unless File.dir?(other), do: git!(context.root, ["clone", "-q", context.server, other])
    commit(other, file, text)
    git!(other, ~w(push -q origin main))
    git!(other, ~w(rev-parse HEAD))
  end

  def head(context), do: git!(context.work, ~w(rev-parse HEAD))

  def run(context, programs, input \\ %{}) do
    input =
      Map.merge(
        %{
          step: 9,
          ticket: %{reference: "#7", title: "Search all links", body: "Add it", comments: []},
          branch: "feat/GH-7-search",
          default_branch: "main",
          checks: [],
          parts: %{}
        },
        input
      )

    attempt = Path.join(context.run, "attempt")
    File.write!(Path.join(attempt, "input.json"), Jason.encode!(input))

    words =
      Enum.flat_map(List.wrap(programs), fn
        {folder, text} -> [folder, text]
        text -> [".", text]
      end)

    env = [
      {"PATH", context.bin <> ":" <> System.get_env("PATH")},
      {"KOBA_WAIT", "0"},
      {"KOBA_TRIES", "8"}
    ]

    command = ["perl", Path.join(context.run, "program.pl"), "run", attempt | words]
    {output, status} = Koba.Command.run(command, cd: context.work, env: env)

    # Koba gets the same result as a line.
    result = attempt |> Path.join("result.json") |> File.read!() |> Jason.decode!()
    events = context.run |> Path.join("events.jsonl") |> File.read!() |> String.split("\n")
    line = events |> Enum.at(-2) |> Jason.decode!()
    assert line["event"] == "program"
    assert line["result"]["programs"] == result["programs"]
    result = line["result"]
    assert {:ok, _} = Koba.Work.Handoff.check(result["handoff"], input.step)

    Map.merge(result, %{"exit" => status, "shown" => output})
  end

  def summary(result), do: result["handoff"]["summary"]
end
