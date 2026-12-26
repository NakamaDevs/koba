defmodule Koba.Sessions.CheckpointTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Koba.CheckpointFixture
  import Koba.GitFixture

  alias Koba.Sessions.{Checkpoint, Git}

  @moduletag :tmp_dir

  defp app!(root, remote \\ "git@github.com:Example/app.git"),
    do: repository!(Path.join(root, "app"), remote)

  defp read!(app) do
    {:ok, %{refs: refs}} = Checkpoint.scan(app)
    {:ok, checkpoints} = Checkpoint.read(app, refs)
    checkpoints
  end

  defp settings!(app, settings) do
    File.mkdir_p!(Path.join(app, ".entire"))
    text = if is_binary(settings), do: settings, else: Jason.encode!(settings)
    File.write!(Path.join(app, ".entire/settings.json"), text)
  end

  defp remote(repo, provider \\ "github"),
    do: %{
      "strategy_options" => %{"checkpoint_remote" => %{"provider" => provider, "repo" => repo}}
    }

  test "K26-AC1 a repository without a sign of Entire gives nothing", %{tmp_dir: root} do
    app = app!(root)
    assert Checkpoint.scan(app) == {:ok, nil}

    sha = checkpoint!(app, id(1), [%{id: "Session-A", prompt: "Hello"}])[id(1)]

    assert {:ok, %{refs: [%{sha: ^sha}], commits: [], absent: [], legacy?: false, fetch: nil}} =
             Checkpoint.scan(app)

    assert [%{id: id, sha: ^sha, branch: "feat/GH-7-example", problems: []} = checkpoint] =
             read!(app)

    assert id == id(1)

    assert checkpoint.sessions == [
             %{
               id: "session-a",
               agent: "Claude Code",
               model: "claude-test-1",
               branch: "feat/GH-7-example",
               time: ~U[2026-06-21 10:00:00.123456Z],
               files: ["lib/example.ex"],
               start: nil,
               tokens: %{input: 1, output: 20, cache_creation: 300, cache_read: 4000},
               transcript: "0/full.jsonl",
               compact: "0/transcript.jsonl",
               prompt: "0/prompt.txt"
             }
           ]
  end

  test "K26-AC4 a checkpoint with two sessions has both, each with its own transcript",
       %{tmp_dir: root} do
    app = app!(root)

    checkpoint!(app, id(1), [
      %{id: "one", transcript: "first\n"},
      %{id: "two", transcript: "second\n", metadata: %{"checkpoint_transcript_start" => 12}}
    ])

    [%{sha: sha, sessions: [one, two]}] = read!(app)
    assert {one.id, one.start, two.id, two.start} == {"one", nil, "two", 12}

    assert Git.objects(app, fn git ->
             for session <- [one, two],
                 do: Git.read(git, "#{sha}:#{session.transcript}", "", &(&2 <> &1))
           end) == {:ok, [{:ok, "first\n"}, {:ok, "second\n"}]}
  end

  test "K26-AC9 a trailer without a ref is absent, and is no error", %{tmp_dir: root} do
    app = app!(root)
    checkpoint!(app, id(1), [%{id: "s"}])
    commit!(app, "one\n\nEntire-Checkpoint: #{String.downcase(id(1))}")
    commit!(app, "two\n\nEntire-Checkpoint: #{id(2)}")

    assert {:ok, %{commits: [_, _], absent: absent, fetch: nil}} = Checkpoint.scan(app)
    assert absent == [id(2)]
  end

  test "K26-AC11 finds the old format, local or remote", %{tmp_dir: root} do
    for {place, index} <-
          Enum.with_index(~w(refs/heads refs/remotes/origin refs/remotes/other)) do
      app = app!(Path.join(root, "#{index}"))
      git!(app, ["update-ref", place <> "/entire/checkpoints/v1", "HEAD"])
      assert {:ok, %{legacy?: true, refs: []}} = Checkpoint.scan(app)
    end
  end

  describe "K26-AC23 the fetch command" do
    @refs "'refs/entire/checkpoints/*:refs/entire/checkpoints/*'"

    test "names the repository of the settings, in the form of the clone", %{tmp_dir: root} do
      app = app!(root)
      settings!(app, remote("Example/app-checkpoints"))

      assert {:ok, %{refs: [], fetch: command}} = Checkpoint.scan(app)

      assert command ==
               "git fetch --no-tags git@github.com:Example/app-checkpoints.git " <> @refs

      git!(app, ["remote", "set-url", "origin", "https://name:secret@github.com/Example/app.git"])
      assert {:ok, %{fetch: command}} = Checkpoint.scan(app)

      assert command ==
               "git fetch --no-tags https://github.com/Example/app-checkpoints.git " <> @refs
    end

    test "names a remote when the settings have no repository", %{tmp_dir: root} do
      app = app!(root)
      commit!(app, "one\n\nEntire-Checkpoint: #{id(1)}")
      assert {:ok, %{fetch: "git fetch --no-tags origin " <> @refs}} = Checkpoint.scan(app)

      git!(app, ["remote", "rename", "origin", "server"])
      assert {:ok, %{fetch: "git fetch --no-tags server " <> @refs}} = Checkpoint.scan(app)

      git!(app, ["config", "--rename-section", "remote.server", "remote.a;touch x"])
      assert {:ok, %{fetch: nil, absent: [_]}} = Checkpoint.scan(app)
    end

    test "is absent for settings that are not valid", %{tmp_dir: root} do
      app = app!(root)

      for repo <- [
            "Example/app;touch x",
            "Example/$(touch x)",
            "Example/`x`",
            "Example/app\n",
            "Example/..",
            "-x/app",
            "app",
            "",
            7
          ] do
        settings!(app, remote(repo))
        assert {:ok, %{fetch: nil}} = Checkpoint.scan(app)
      end

      settings!(app, remote("name_example/app.x_1"))
      assert {:ok, %{fetch: "git fetch" <> _}} = Checkpoint.scan(app)

      settings!(app, remote("Example/app", "gitlab"))
      assert {:ok, %{fetch: nil}} = Checkpoint.scan(app)
      settings!(app, %{"strategy_options" => %{"checkpoint_remote" => "Example/app"}})
      assert {:ok, %{fetch: nil}} = Checkpoint.scan(app)
    end

    test "settings that Koba cannot read are still a sign of Entire", %{tmp_dir: root} do
      app = app!(root)

      for text <- ["{", "[]", ~s({"strategy_options": 7})] do
        settings!(app, text)
        assert {:ok, %{refs: []}} = Checkpoint.scan(app)
      end
    end
  end

  test "K26-AC21 a scan and a read change nothing", %{tmp_dir: root} do
    app = app!(root)
    checkpoint!(app, id(1), [%{id: "s"}])
    commit!(app, "one\n\nEntire-Checkpoint: #{id(1)}")
    before = snapshot(app)
    read!(app)
    assert snapshot(app) == before
  end

  test "K26-AC22 metadata that is not on this computer is a problem, and Git fetches nothing",
       %{tmp_dir: root} do
    app = app!(root)
    git!(app, ["config", "uploadpack.allowFilter", "true"])
    checkpoint!(app, id(1), [%{id: "s"}])
    clone = Path.join(root, "clone")
    git!(root, ["clone", "-q", "--no-checkout", "--filter=blob:none", "file://" <> app, clone])
    git!(clone, ["fetch", "-q", "origin", "refs/entire/*:refs/entire/*"])
    before = snapshot(clone)

    assert [%{sessions: [], problems: [:missing]}] = read!(clone)
    assert snapshot(clone) == before
  end

  test "refuses a path that leaves the checkpoint", %{tmp_dir: root} do
    app = app!(root)

    for {path, number} <-
          Enum.with_index([
            "/../secret",
            "0/../../x",
            "//0/full.jsonl",
            "0/a\nb",
            "0/\u007f",
            "/",
            7
          ]) do
      checkpoint!(app, id(number), [
        %{id: "bad", paths: %{"transcript" => path}},
        %{id: "good"}
      ])
    end

    checkpoints = read!(app)
    assert length(checkpoints) == 7

    for checkpoint <- checkpoints do
      assert checkpoint.problems == [:path]

      assert [%{id: "bad", transcript: nil}, %{id: "good", transcript: "1/full.jsonl"}] =
               checkpoint.sessions
    end

    checkpoint!(app, id(8), [%{id: "bad", paths: %{"metadata" => "/../x"}}, %{id: "good"}])
    assert %{problems: [:path], sessions: [%{id: "good"}]} = List.last(read!(app))
  end

  test "K26-AC12 broken metadata does not hide the other checkpoints, and is not in the log",
       %{tmp_dir: root} do
    app = app!(root)

    checkpoints!(app, [
      {id(1), files: %{"metadata.json" => ~s({"hidden-word)}},
      {id(2), files: %{"metadata.json" => ~s(["hidden-word"])}},
      {id(3), metadata: %{"sessions" => "hidden-word"}},
      {id(4), metadata: %{"sessions" => ["hidden-word"]}},
      {id(5), sessions: [%{id: 7}, %{id: "good"}]},
      {id(6), sessions: [%{id: "s"}], files: %{"metadata.json" => nil}},
      {id(7),
       sessions: [%{id: "s"}], files: %{"0/metadata.json" => String.duplicate(" ", 9_000_000)}}
    ])

    log =
      capture_log(fn ->
        assert Enum.map(read!(app), &{&1.problems, Enum.map(&1.sessions, fn s -> s.id end)}) == [
                 {[:broken], []},
                 {[:broken], []},
                 {[:broken], []},
                 {[:broken], []},
                 {[:broken], ["good"]},
                 {[:missing], []},
                 {[:large], []}
               ]
      end)

    refute log =~ "hidden-word"
  end

  test "a field with an unexpected type is absent", %{tmp_dir: root} do
    app = app!(root)

    metadata = %{
      "agent" => 7,
      "model" => nil,
      "branch" => %{},
      "created_at" => "yesterday",
      "files_touched" => ["a", 7, nil],
      "checkpoint_transcript_start" => -1,
      "session_token_usage" => %{"input_tokens" => "many", "output_tokens" => 2}
    }

    checkpoint!(app, id(1), [%{id: "s", metadata: metadata}], metadata: %{"branch" => 7})
    assert [%{branch: nil, problems: [], sessions: [session]}] = read!(app)

    assert %{agent: nil, model: nil, branch: nil, files: ["a"], start: nil} = session
    assert session.tokens == %{input: 0, output: 2, cache_creation: 0, cache_read: 0}
    # The time in the invented ULID.
    assert session.time == Checkpoint.time(id(1))
    assert session.time.year in 2025..2026
  end

  test "gives the time of a ULID" do
    # The example of the specification of ULID: 1469918176385 milliseconds.
    assert Checkpoint.time("01ARYZ6S41TSV4RRFFQ69G5FAV") == ~U[2016-07-30 22:36:16.385Z]
  end

  test "a time that no calendar has does not stop the read", %{tmp_dir: root} do
    app = app!(root)
    far = String.duplicate("7", 26)
    checkpoint!(app, far, [%{id: "s", metadata: %{"created_at" => nil}}])
    assert [%{id: ^far, sessions: [%{time: nil}], problems: []}] = read!(app)
  end
end
