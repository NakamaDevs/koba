defmodule Koba.SessionsTest do
  use Koba.DataCase, async: true

  import ExUnit.CaptureLog
  import Koba.CheckpointFixture, except: [line: 1]
  import Koba.GitFixture
  import Koba.TranscriptFixture

  alias Koba.{Sessions, Tasks}
  alias Koba.Sessions.{Commit, Repository, SavedCheckpoint, Session}

  @moduletag :tmp_dir

  setup %{tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    %{app: app, folders: [{"Example/app", app}]}
  end

  defp index!(folders) do
    assert {:ok, _} = Sessions.observe(folders)
    Sessions.read_titles(folders)
  end

  defp at(time), do: %{"created_at" => time}

  defp all, do: Sessions.list(nil, 100)

  test "K26-AC1 keeps only a repository with a sign of Entire", %{app: app, tmp_dir: root} do
    other = repository!(Path.join(root, "other"), "git@github.com:Example/other.git")
    checkpoint!(app, id(1), [%{id: "s"}])

    assert {:ok, "1 repository with Entire, 1 checkpoint, 1 new"} =
             Sessions.observe([{"Example/app", app}, {"Example/other", other}])

    assert [%{repository: "Example/app", read_at: %DateTime{}, error: nil}] =
             Sessions.repositories()

    # The next read finds a first checkpoint, and a repository whose checkpoints are gone.
    checkpoint!(other, id(2), [%{id: "t"}])
    git!(app, ["update-ref", "-d", ref(id(1))])

    assert {:ok, "1 repository with Entire, 1 checkpoint, 1 new"} =
             Sessions.observe([{"Example/app", app}, {"Example/other", other}])

    assert [%{repository: "Example/other"}] = Sessions.repositories()
    assert [%{session: "t"}] = all()
  end

  test "K26-AC23 the command follows a change of the remote", %{app: app, folders: folders} do
    commit!(app, "one\n\nEntire-Checkpoint: #{id(1)}")
    assert {:ok, _} = Sessions.observe(folders)
    assert [%{fetch: "git fetch --no-tags origin " <> _}] = Sessions.repositories()

    git!(app, ["remote", "rename", "origin", "server"])
    assert {:ok, _} = Sessions.observe(folders)
    assert [%{fetch: "git fetch --no-tags server " <> _}] = Sessions.repositories()
  end

  test "K26-AC2 the newest checkpoint says the time, the branch, and the tokens", context do
    checkpoints!(context.app, [
      {id(1),
       sessions: [
         %{
           id: "one",
           metadata: Map.merge(at("2026-06-20T10:00:00Z"), %{"branch" => "old", "model" => "m-1"})
         }
       ]},
      {id(3),
       sessions: [
         %{
           id: "one",
           metadata:
             Map.merge(at("2026-06-22T10:00:00Z"), %{
               "branch" => "new",
               "model" => nil,
               "session_token_usage" => %{"input_tokens" => 7, "output_tokens" => 5}
             })
         }
       ]},
      {id(2), sessions: [%{id: "two", metadata: at("2026-06-21T10:00:00Z")}]}
    ])

    assert {:ok, _} = Sessions.observe(context.folders)
    assert [%{session: "one"} = one, %{session: "two", checkpoints: 1}] = all()

    assert %{branch: "new", model: "m-1", checkpoints: 2, title: nil, read_sha: nil} = one
    assert one.started_at == ~U[2026-06-20 10:00:00.000000Z]
    assert one.last_at == ~U[2026-06-22 10:00:00.000000Z]
    assert one.tokens == %{"input" => 7, "output" => 5, "cache_creation" => 0, "cache_read" => 0}

    # The next page starts after the last row of this one.
    assert [%{session: "one"} = last] = Sessions.list(nil, 1)
    assert [%{session: "two"}] = Sessions.list(nil, 10, last)
    assert Sessions.list("Example/none", 10) == []
  end

  test "K26-AC3 the title is the last ai-title, or the first prompt", context do
    checkpoint!(context.app, id(1), [
      %{id: "one", transcript: text(records())},
      %{id: "two", transcript: text([human("The first prompt", 1), human("Another", 2)])}
    ])

    assert {:ok, "2 titles read"} = index!(context.folders)
    assert %{"one" => one, "two" => two} = Map.new(all(), &{&1.session, &1})
    assert {one.title, two.title} == {"The last title", "The first prompt"}
    assert %{"prompts" => 3, "tools" => 7, "groups" => %{"bash" => 2}} = one.counts
  end

  test "K26-AC4 two sessions in one checkpoint are two sessions", context do
    checkpoint!(context.app, id(1), [%{id: "one"}, %{id: "two"}, %{id: "ONE"}])
    assert {:ok, _} = Sessions.observe(context.folders)

    assert all() |> Enum.map(&{&1.session, &1.checkpoints}) |> Enum.sort() == [
             {"one", 1},
             {"two", 1}
           ]
  end

  test "K26-AC9 keeps the commits with their tickets, and the absent checkpoints", context do
    checkpoint!(context.app, id(1), [%{id: "s"}])
    commit!(context.app, "secret subject\n\nRefs #7\n\nEntire-Checkpoint: #{id(1)}")
    commit!(context.app, "two\n\nEntire-Checkpoint: #{id(2)}")

    assert {:ok, _} = Sessions.observe(context.folders)
    assert [%{absent: [absent]}] = Sessions.repositories()
    assert absent == id(2)

    commits = Repo.all(from c in Commit, order_by: c.checkpoints)
    assert [%{tickets: ["7"], checkpoints: [_]}, %{tickets: []}] = commits

    # A branch that is gone takes its commit away.
    git!(context.app, ~w(reset -q --hard HEAD~1))
    git!(context.app, ~w(reflog expire --expire=now --all))
    assert {:ok, _} = Sessions.observe(context.folders)
    assert [%{tickets: ["7"]}] = Repo.all(Commit)
    assert [%{absent: []}] = Sessions.repositories()
  end

  test "K26-AC21 the index changes nothing in the clone", context do
    checkpoint!(context.app, id(1), [%{id: "s", transcript: text(records())}])
    before = snapshot(context.app)
    assert {:ok, "1 title read"} = index!(context.folders)
    assert snapshot(context.app) == before
  end

  test "K26-AC24 no table has a text of the transcript except the title", context do
    word = "xylophone"

    transcript =
      text([
        human("The title", 1),
        human("Then #{word}", 2),
        assistant("m1", [think(word), say(word), call("c1", "Bash", %{"command" => word})], 3),
        result("c1", word, 4)
      ])

    checkpoint!(context.app, id(1), [%{id: "s", transcript: transcript, prompt: word}])
    commit!(context.app, "#{word}\n\n#{word}\n\nEntire-Checkpoint: #{id(1)}")

    log =
      capture_log(fn ->
        Tasks.record("read-sessions", "manual", Sessions.steps(context.folders))
      end)

    refute log =~ word
    assert [%{title: "The title"}] = all()

    %{rows: tables} =
      Repo.query!("SELECT tablename FROM pg_tables WHERE schemaname = 'public'")

    for [table] <- tables do
      %{rows: rows} =
        Repo.query!(~s(SELECT t::text FROM "#{table}" t WHERE t::text LIKE $1), ["%#{word}%"])

      assert rows == [], table
    end

    # The runs also have no title, and no ID of the session.
    [run | _] = Tasks.history("read-sessions", 1) |> elem(0)
    refute inspect(run) =~ "The title"
    assert run.steps["titles"]["text"] == "1 title read"
  end

  describe "K26-AC25" do
    setup context do
      checkpoints!(context.app, [
        {id(1), sessions: [%{id: "one", transcript: text([human("One", 1)])}]},
        {id(2), sessions: [%{id: "two", transcript: text([human("Two", 1)])}]}
      ])

      assert {:ok, "2 titles read"} = index!(context.folders)
      :ok
    end

    test "a read without a new checkpoint reads nothing again", context do
      rows = Repo.all(SavedCheckpoint)

      assert {:ok, "1 repository with Entire, 2 checkpoints, 0 new"} =
               Sessions.observe(context.folders)

      assert {:ok, "0 titles read"} = Sessions.read_titles(context.folders)
      assert Repo.all(SavedCheckpoint) == rows
    end

    test "a new checkpoint causes a read of its session only", context do
      more = text([human("One", 1), title("One is better")])
      checkpoint!(context.app, id(3), [%{id: "one", transcript: more}])
      # The old transcript of the other session would now give another title.
      Repo.update_all(from(s in Session, where: s.session == "two"), set: [title: "Kept"])

      assert {:ok, "1 repository with Entire, 3 checkpoints, 1 new"} =
               Sessions.observe(context.folders)

      assert [%{title: "One"}] = Enum.filter(all(), &(&1.session == "one"))
      assert {:ok, "1 title read"} = Sessions.read_titles(context.folders)

      assert all() |> Enum.map(&{&1.session, &1.title, &1.checkpoints}) |> Enum.sort() ==
               [{"one", "One is better", 2}, {"two", "Kept", 1}]
    end

    test "a new version of the rules causes a new read", context do
      Repo.update_all(Repository, set: [state: "a state with version 0"])
      Repo.update_all(Session, set: [read_version: 0])
      Repo.update_all(SavedCheckpoint, set: [version: 0])

      assert {:ok, "1 repository with Entire, 2 checkpoints, 2 new"} =
               Sessions.observe(context.folders)

      assert {:ok, "2 titles read"} = Sessions.read_titles(context.folders)
      assert length(all()) == 2
    end

    test "a ref that moved or is gone changes the sessions", context do
      for number <- 1..2, do: git!(context.app, ["update-ref", "-d", ref(id(number))])
      checkpoint!(context.app, id(1), [%{id: "three"}], metadata: %{"branch" => "other"})

      assert {:ok, "1 repository with Entire, 1 checkpoint, 1 new"} =
               Sessions.observe(context.folders)

      assert [%{session: "three"}] = all()
    end
  end

  test "a read with an error keeps the rows, and says only the kind", context do
    checkpoint!(context.app, id(1), [%{id: "s"}])
    index!(context.folders)
    gone = [{"Example/app", context.app <> "-gone"}]

    log =
      capture_log(fn ->
        assert {:error, "1 of 1 repository failed: git"} = Sessions.observe(gone)
      end)

    refute log =~ context.app
    assert [%{error: "git", read_at: %DateTime{}}] = Sessions.repositories()
    assert [%{session: "s"}] = all()

    # Its transcripts wait for a good read.
    Repo.update_all(Session, set: [read_sha: nil])
    assert {:ok, "0 titles read"} = Sessions.read_titles(gone)

    assert {:ok, _} = Sessions.observe(context.folders)
    assert [%{error: nil}] = Sessions.repositories()
  end

  test "a repository that is gone leaves the index, but not when the workspace is empty",
       context do
    checkpoint!(context.app, id(1), [%{id: "s"}])
    index!(context.folders)

    assert {:ok, _} = Sessions.observe([])
    assert [_] = all()

    other = repository!(Path.join(context.tmp_dir, "other"), "git@github.com:Example/other.git")
    assert {:ok, _} = Sessions.observe([{"Example/other", other}])
    assert {all(), Sessions.repositories(), Repo.all(SavedCheckpoint)} == {[], [], []}
  end

  test "K26-AC22 a missing object is a problem, and the next read tries it again", context do
    word = text([human("Late", 1)])
    checkpoint!(context.app, id(1), [%{id: "s", transcript: word}])
    # The fixture makes a pack, so the object leaves it first.
    object = git!(context.app, ["rev-parse", "#{ref(id(1))}:0/full.jsonl"])
    pack = Path.wildcard(Path.join(context.app, ".git/objects/pack/*.pack"))
    away = Path.join(context.tmp_dir, "away")
    File.mkdir_p!(away)

    for file <- pack do
      moved = Path.join(away, Path.basename(file))
      File.rename!(file, moved)
      File.rm(String.replace_suffix(file, ".pack", ".idx"))

      {_, 0} =
        System.cmd("sh", [
          "-c",
          ~s(git -C "$1" unpack-objects -q < "$2"),
          "sh",
          context.app,
          moved
        ])
    end

    <<folder::binary-size(2), name::binary>> = object
    file = Path.join(context.app, ".git/objects/#{folder}/#{name}")
    File.rename!(file, Path.join(away, name))

    assert {:ok, "0 titles read, 1 not readable: missing"} = index!(context.folders)
    assert [%{title: nil, problem: "missing", read_sha: "" <> _}] = all()

    File.rename!(Path.join(away, name), file)
    assert {:ok, "1 title read"} = Sessions.read_titles(context.folders)
    assert [%{title: "Late", problem: nil}] = all()
  end

  test "K26-AC13 hostile metadata does not stop the index", context do
    hostile = %{
      "branch" => "a\0b<script>" <> String.duplicate("x", 5000),
      "agent" => "\0",
      "created_at" => "-0001-01-01T00:00:00Z",
      "checkpoint_transcript_start" => Integer.pow(10, 40),
      "files_touched" => ["a\0.ex"]
    }

    checkpoints!(context.app, [
      {id(1), sessions: [%{id: "s", metadata: hostile}]},
      {id(2), sessions: [%{id: String.duplicate("long", 5000)}, %{id: "nul\0"}]},
      {"7ZZZZZZZZZ0000000000000001", sessions: [%{id: "late", metadata: at("bad")}]},
      {id(4), sessions: [%{id: "good"}], files: %{"metadata.json" => "{"}}
    ])

    assert {:ok, "1 repository with Entire, 4 checkpoints, 4 new"} =
             Sessions.observe(context.folders)

    assert ["late", "s"] = all() |> Enum.map(& &1.session) |> Enum.sort()

    assert %{branch: "ab<script>" <> _ = branch, agent: nil} =
             Enum.find(all(), &(&1.session == "s"))

    assert String.length(branch) <= 250

    assert [%{problems: %{"broken" => 2}}] = Sessions.repositories()

    assert {:ok, "1 repository with Entire, 4 checkpoints, 0 new"} =
             Sessions.observe(context.folders)
  end
end
