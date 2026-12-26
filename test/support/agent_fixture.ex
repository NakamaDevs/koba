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

    trust = %{projects: %{workspace => %{hasTrustDialogAccepted: true}}}
    File.write!(Path.join(home, ".claude.json"), Jason.encode!(trust))

    source = GitFixture.repository!(Path.join(root, "source"), "none")
    GitFixture.git!(root, ["clone", "-q", source, Path.join(workspace, "repo")])

    program!(bin, "claude", """
    #!/bin/sh
    model=
    case " $* " in *" --settings "*) ;; *" --json-schema "*) model=plan ;; *" --system-prompt "*) model=report ;; esac
    if [ $model ]; then
      printf '%s\\n' "$@" > "#{root}/$model.args"; cat > "#{root}/$model.prompt"
      env | cut -d= -f1 > "#{root}/$model.env"; echo $$ > "#{root}/model.pid"
      case " $* " in *" stream-json "*) cat "#{root}/stream.jsonl" ;; esac
      while [ -e "#{root}/hold" ]; do sleep 0.05; done
      [ -e "#{root}/break" ] && { echo "It broke"; exit 1; }
      cat "#{root}/$model.json"; exit 0
    fi
    settings= place=rex
    printf '%s\\n' "$@" > "#{root}/claude.args"
    while [ $# -gt 0 ]; do
      case $1 in --settings) settings=$2 ;; --print) place=headless ;; esac
      last=$1; shift
    done
    run=$(dirname "$settings")
    pwd > "#{root}/claude.folder"
    if [ -e "#{root}/silent" ]; then
      [ -e "$run/claude.pl" ] && kill -9 $PPID
      exit 0
    fi
    [ $place = headless ] && cat > "#{root}/claude.prompt" || printf '%s' "$last" > "#{root}/claude.prompt"
    echo '{"hook_event_name":"UserPromptSubmit","prompt":"Work"}' | perl "$run/event.pl"
    if [ -e "$run/claude.pl" ]; then
      # A session of one step. The test says what it does, and which result it gives.
      step=$(cat "$run/step-number")
      echo "$step" >> "#{root}/claude.steps"
      cp "#{root}/claude.prompt" "#{root}/prompt.$step"
      echo x >> "#{root}/turns"
      [ -e "#{root}/stream.$step" ] && cat "#{root}/stream.$step"
      # The turn stops after these lines of hooks, and its program does not end.
      for file in "#{root}"/hang.*; do
        [ -e "$file" ] || continue
        mv "$file" "#{root}/hung"
        while IFS= read -r line; do printf '%s' "$line" | perl "$run/event.pl"; done < "#{root}/hung"
        # The program of the turn ends with this error.
        [ -e "#{root}/exits" ] && exec perl -MJSON::PP -e 'my $h = decode_json(<STDIN>);
          print encode_json($_), "\\n" for
            {type => "assistant", error => $h->{error}, message => {content => []}},
            {type => "result", is_error => JSON::PP::true, result => $h->{last_assistant_message}}' \\
          < "#{root}/hung"
        # The false Rex waits for the end of its program, so nothing of it stays there.
        [ "$KOBA_FALSE_REX" ] && kill -9 $PPID && exit 0
        echo $$ > "#{root}/pid"; exec sleep 1000
      done
      while [ -e "#{root}/hold" ]; do sleep 0.05; done
      [ -e "#{root}/break" ] && { echo "It broke"; exit 1; }
      [ -e "#{root}/do.$step" ] && sh "#{root}/do.$step"
      echo '{"hook_event_name":"Stop","last_assistant_message":"Done"}' | perl "$run/event.pl"
      output=
      if [ -e "#{root}/forget" ]; then rm "#{root}/forget"
      elif [ ! -e "#{root}/mute" ]; then
        file="#{root}/handoff.$step"
        [ -e "$file" ] || { file="$run/default.json"; echo '{"result":"done","summary":"Good."}' > "$file"; }
        { printf '{"hook_event_name":"PreToolUse","tool_name":"StructuredOutput","tool_input":'
          cat "$file"; printf '}'; } | perl "$run/event.pl" > "$run/answer"
        # The hook refuses a wrong result, as the real program does.
        if [ -s "$run/answer" ]; then cat "$run/answer" >> "#{root}/handoff.log"
        else output=",\\"structured_output\\":$(tr -d '\\n' < "$file")"; fi
      fi
      printf '{"type":"result","is_error":false,"result":"Done","total_cost_usd":0.25%s}\\n' "$output"
      exit 0
    fi
    "$run/step" 7 "Write the tests"
    echo '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"secret","description":"Run it"}}' | perl "$run/event.pl"
    while [ -e "#{root}/hold" ]; do sleep 0.05; done
    [ -e "#{root}/break" ] && { echo "It broke"; exit 1; }
    if [ -e "#{root}/ask.json" ]; then
      "$run/ask" "#{root}/ask.json" > "#{root}/ask.log" 2>&1
      echo $? > "#{root}/ask.status"
      mv "#{root}/ask.json" "#{root}/asked.json"
      echo '{"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{}}' | perl "$run/event.pl"
    fi
    echo '{"hook_event_name":"Stop","last_assistant_message":"Which color?"}' | perl "$run/event.pl"
    [ -e "#{root}/linger" ] && sleep 1
    echo '{"is_error":false,"result":"Which color?","total_cost_usd":0.25}'
    """)

    program!(bin, "rex", """
    #!/bin/sh
    printf '%s\\n' "$*" >> "#{root}/rex.log"
    [ "$1" = -S ] && shift 2
    case "$1 $2" in
      "window new")
        [ -e "#{root}/nosession" ] && { rm "#{root}/nosession"; echo 'Error: session target "session:1" not found'; exit 1; }
        echo x >> "#{root}/tabs"
        n=$(wc -l < "#{root}/tabs" | tr -d ' ')
        while [ "$1" != -- ]; do shift; done; shift
        rm -f "#{root}/stopped"
        KOBA_FALSE_REX=1 HOME="#{home}" PATH="#{bin}:$PATH" "$@" > "#{root}/tab.$n" 2>&1
        echo "{\\"window_id\\":\\"w$n\\",\\"block_ids\\":[\\"block:t$n\\"]}" ;;
      "window ls") cat "#{root}/windows.json" ;;
      "server status") echo "  https: https://here.example.ts.net" ;;
      "hosts check") echo '{"hosts":[{"label":"mini","status":"reachable","endpoint":"https://mini.example.ts.net"},{"label":"old","status":"unreachable","endpoint":"ssh://old"}]}' ;;
      "send "*) [ -e "#{root}/deaf" ] && { echo "Error: the server does not answer"; exit 1; }; exit 0 ;;
      "send-key "*) case "$*" in *ctrl+c) touch "#{root}/stopped" ;; esac ;;
      "client ls") cat "#{root}/clients.json" ;;
      "new "*)
        [ -e "#{root}/refuse" ] && { echo "Error: no Rex server"; exit 1; }
        while [ "$1" != -- ]; do shift; done; shift
        if [ "$1" = perl ]; then
          # The terminal of a model goes on after this answer, as in the real program.
          rm -f "#{root}/terminal.pid"
          KOBA_SYNTHETIC_KEY=synthetic HOME="#{home}" PATH="#{bin}:$PATH" perl -MPOSIX=setsid -e \\
            'setsid; open F, ">", shift; print F $$; close F; exec @ARGV' "#{root}/terminal.pid" "$@" \\
            > "#{root}/terminal" 2>&1 < /dev/null &
          while [ ! -s "#{root}/terminal.pid" ]; do sleep 0.01; done
          echo '{"session_id":"session:1","initial_windows":[{"window_id":"w","block_ids":["block:1"]}]}'
          exit 0
        fi
        KOBA_FALSE_REX=1 HOME="#{home}" PATH="#{bin}:$PATH" "$@" > /dev/null 2>&1
        echo '{"session_id":"session:1","initial_windows":[{"window_id":"w","block_ids":["block:1"]}]}' ;;
      "block call")
        [ -e "#{root}/lost" ] && { echo "Error: the server does not answer"; exit 1; }
        [ -e "#{root}/closed" ] && { echo 'Error: block target not found'; exit 1; }
        if [ -s "#{root}/terminal.pid" ] && ! kill -0 "$(cat "#{root}/terminal.pid")" 2> /dev/null; then
          echo 'Error: block target not found'; exit 1
        fi
        [ -e "#{root}/ended" ] || [ -e "#{root}/stopped" ] && { echo '{"last_exit":{"exit_code":1}}'; exit 0; }
        echo '{"last_exit":null}' ;;
      "block close")
        [ -e "#{root}/down" ] && { echo "Error: no answer"; exit 1; }
        [ -s "#{root}/terminal.pid" ] && kill -HUP "$(cat "#{root}/terminal.pid")" 2> /dev/null
        exit 0 ;;
      "block ls")
        [ -e "#{root}/other" ] && echo '{"blocks":[{"block_id":"block:2"}]}' || echo '{"blocks":[]}' ;;
      "capture "*)
        if [ -e "#{root}/trust" ]; then
          grep -q 'block:1 down' "#{root}/rex.log" && no=' ' yes='❯' || { no='❯'; yes=' '; }
          printf '%s\\n' "$no No, exit" "$yes Yes, I trust this repository"
        else
          echo "1. Yes  2. No"
        fi ;;
    esac
    """)

    File.write!(Path.join(root, "stream.jsonl"), stream())
    File.write!(Path.join(root, "report.json"), report())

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

  # A synthetic sample of `--output-format stream-json`, with control characters.
  defp stream do
    [
      %{type: "system", subtype: "init"},
      delta("I read \e]0;title\a\e[31mthe "),
      delta("spec\u009b first ✓\nand then"),
      %{type: "stream_event", event: %{type: "content_block_stop", index: 0}},
      tool("Read", %{file_path: "docs/spec.md\e[2J"}),
      %{
        type: "user",
        message: %{content: [%{type: "tool_result", content: "CONTENT OF THE FILE"}]},
        tool_use_result: %{file: %{content: "CONTENT OF THE FILE"}}
      },
      tool("Grep", %{pattern: "def run", path: "lib"})
    ]
    |> Enum.map_join(&(Jason.encode!(&1) <> "\n"))
  end

  defp delta(text) do
    delta = %{type: "text_delta", text: text}
    %{type: "stream_event", event: %{type: "content_block_delta", index: 0, delta: delta}}
  end

  defp tool(name, input),
    do: %{
      type: "assistant",
      message: %{content: [%{type: "tool_use", name: name, input: input}]}
    }

  defp report do
    usage = %{input_tokens: 2, cache_read_input_tokens: 8, output_tokens: 5}
    answer = %{type: "result", is_error: false, result: "All good", usage: usage}
    Jason.encode!(Map.put(answer, :total_cost_usd, 0.1)) <> "\n"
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

  @doc "The next turn of the program `claude` asks these questions. A question has only its changes."
  def ask!(root, questions \\ [%{}]) do
    questions = Enum.map(questions, &Map.merge(question(), &1))
    File.write!(Path.join(root, "ask.json"), Jason.encode!(%{questions: questions}))
  end

  def question do
    %{
      "question" => "Which format does the export use?",
      "why_now" => "The tests need one format before the code starts.",
      "facts" => [
        %{"text" => "The users import CSV files.", "url" => "https://example.test/import"}
      ],
      "answers" => [
        %{"name" => "JSON", "result" => "Keeps the types.", "can_undo" => true},
        %{"name" => "CSV", "result" => "Opens in each spreadsheet.", "can_undo" => false}
      ],
      "recommended" => %{"answer" => "CSV", "reason" => "The users already have CSV files."},
      "waits" => "The code of the export.",
      "continues" => "The agent finishes the page."
    }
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

  @doc "Waits for something that sends no message, such as a file or a program."
  def wait_until(check, left \\ 250) do
    cond do
      check.() -> :ok
      left == 0 -> raise "It did not occur"
      true -> receive(do: (:never -> :ok), after: (20 -> wait_until(check, left - 1)))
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
