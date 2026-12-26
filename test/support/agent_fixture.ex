defmodule Koba.AgentFixture do
  @moduledoc """
  A workspace with one clone, and programs with the names `claude` and `rex` that write down what
  they get. `claude` calls the hook of Koba, as the real program does.
  """

  import ExUnit.Callbacks

  alias Koba.GitFixture

  def agents!(repository \\ "example/repo") do
    root = Path.join(System.tmp_dir!(), "koba-agents-#{System.unique_integer([:positive])}")
    workspace = Path.join(root, "workspace")
    home = Path.join(root, "home")
    bin = Path.join(root, "bin")
    Enum.each([workspace, home, bin], &File.mkdir_p!/1)

    source = GitFixture.repository!(Path.join(root, "source"), "none")
    GitFixture.git!(root, ["clone", "-q", source, Path.join(workspace, "repo")])

    program!(bin, "claude", """
    #!/bin/sh
    case " $* " in *" --json-schema "*)
      printf '%s\\n' "$@" > "#{root}/plan.args"; cat > "#{root}/plan.prompt"
      [ -e "#{root}/break" ] && { echo "It broke"; exit 1; }
      cat "#{root}/plan.json"; exit 0 ;;
    esac
    settings= place=rex
    printf '%s\\n' "$@" > "#{root}/claude.args"
    while [ $# -gt 0 ]; do
      case $1 in --settings) settings=$2 ;; --print) place=headless ;; esac
      last=$1; shift
    done
    run=$(dirname "$settings")
    pwd > "#{root}/claude.folder"
    [ -e "#{root}/silent" ] && exit 0
    [ $place = headless ] && cat > "#{root}/claude.prompt" || printf '%s' "$last" > "#{root}/claude.prompt"
    echo '{"hook_event_name":"UserPromptSubmit","prompt":"Work"}' | perl "$run/event.pl"
    "$run/step" 7 "Write the tests"
    echo '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"secret","description":"Run it"}}' | perl "$run/event.pl"
    while [ -e "#{root}/hold" ]; do sleep 0.05; done
    [ -e "#{root}/break" ] && { echo "It broke"; exit 1; }
    echo '{"hook_event_name":"Stop","last_assistant_message":"Which color?"}' | perl "$run/event.pl"
    echo '{"is_error":false,"result":"Which color?","total_cost_usd":0.25}'
    """)

    program!(bin, "rex", """
    #!/bin/sh
    printf '%s\\n' "$*" >> "#{root}/rex.log"
    [ "$1" = -S ] && shift 2
    case "$1 $2" in
      "server status") echo "  https: https://here.example.ts.net" ;;
      "hosts check") echo '{"hosts":[{"label":"mini","status":"reachable","endpoint":"https://mini.example.ts.net"},{"label":"old","status":"unreachable","endpoint":"ssh://old"}]}' ;;
      "client ls") cat "#{root}/clients.json" ;;
      "new "*)
        while [ "$1" != -- ]; do shift; done; shift
        HOME="#{home}" PATH="#{bin}:$PATH" "$@" > /dev/null 2>&1
        echo '{"session_id":"session:1","initial_windows":[{"window_id":"w","block_ids":["block:1"]}]}' ;;
      "block call")
        [ -e "#{root}/closed" ] && { echo 'Error: block target not found'; exit 1; }
        echo '{"last_exit":null}' ;;
      "block ls") echo '{"blocks":[]}' ;;
      "capture "*)
        if [ -e "#{root}/trust" ]; then
          grep -q 'block:1 down' "#{root}/rex.log" && no=' ' yes='❯' || { no='❯'; yes=' '; }
          printf '%s\\n' "$no No, exit" "$yes Yes, I trust this repository"
        else
          echo "1. Yes  2. No"
        fi ;;
    esac
    """)

    program!(bin, "open", """
    #!/bin/sh
    printf '%s\\n' "$*" >> "#{root}/open.log"
    """)

    saved =
      for key <- [:workspace, :rex, :open, :work_environment],
          do: {key, Application.get_env(:koba, key)}

    Application.put_env(:koba, :workspace, workspace)
    Application.put_env(:koba, :rex, Path.join(bin, "rex"))
    Application.put_env(:koba, :open, Path.join(bin, "open"))

    Application.put_env(:koba, :work_environment, [
      {"HOME", home},
      {"PATH", bin <> ":" <> System.get_env("PATH")}
    ])

    on_exit(fn ->
      for {key, value} <- saved do
        if value,
          do: Application.put_env(:koba, key, value),
          else: Application.delete_env(:koba, key)
      end

      File.rm_rf(root)
    end)

    config = %{
      "schema_version" => 1,
      "repositories" => [%{"repository" => repository, "path" => "repo"}]
    }

    file = Path.join(root, "koba.json")
    File.write!(file, Jason.encode!(config))
    :ok = Koba.Workspace.read_config(file)

    start_supervised!({Task.Supervisor, name: Koba.Work.Programs})
    start_supervised!({Koba.Work.Server, tick: nil})
    Koba.Work.subscribe()
    root
  end

  @doc "Puts files on the default branch of the server, and fetches them in the clone."
  def instructions!(root, files) do
    source = Path.join(root, "source")

    for {path, text} <- files do
      File.mkdir_p!(Path.dirname(Path.join(source, path)))
      File.write!(Path.join(source, path), text)
    end

    GitFixture.git!(source, ["add", "-A"])
    GitFixture.git!(source, ["commit", "-q", "-m", "instructions"])
    GitFixture.git!(Path.join(root, "workspace/repo"), ["fetch", "-q"])
  end

  @doc "Waits for a run with this condition."
  def wait_for(id, condition) do
    run = Koba.Work.get(id)

    if condition.(run) do
      run
    else
      receive do
        :work_changed -> wait_for(id, condition)
      after
        5_000 -> raise "The run stays: #{inspect(Koba.Work.get(id))}"
      end
    end
  end

  @doc "Lets Koba look at the agents again and again, because it asks Rex only in some looks."
  def look_for(id, condition, left \\ 100) do
    run = Koba.Work.get(id)

    cond do
      condition.(run) ->
        run

      left == 0 ->
        raise "The run stays: #{inspect(run)}"

      true ->
        look()
        Process.sleep(50)
        look_for(id, condition, left - 1)
    end
  end

  def look, do: send(Koba.Work.Server, :look)
  def read(root, name), do: File.read!(Path.join(root, name))

  defp program!(bin, name, text) do
    path = Path.join(bin, name)
    File.write!(path, text)
    File.chmod!(path, 0o755)
  end
end
