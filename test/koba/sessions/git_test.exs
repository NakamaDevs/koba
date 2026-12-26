defmodule Koba.Sessions.GitTest do
  use ExUnit.Case, async: true

  import Koba.CheckpointFixture
  import Koba.GitFixture

  alias Koba.Sessions.Git

  @moduletag :tmp_dir

  defp app!(root), do: repository!(Path.join(root, "app"), "git@github.com:Example/app.git")

  defp whole(git, name), do: Git.read(git, name, "", &(&2 <> &1))

  test "gives each checkpoint ref with its commit", %{tmp_dir: root} do
    app = app!(root)
    assert Git.refs(app) == {:ok, []}

    shas = checkpoints!(app, [{id(1), []}, {id(2), []}])
    git!(app, ["update-ref", "refs/entire/checkpoints/xx/not-an-id", "HEAD"])
    git!(app, ["update-ref", "refs/entire/other/01/#{id(3)}", "HEAD"])

    assert Git.refs(app) ==
             {:ok, [%{id: id(1), sha: shas[id(1)]}, %{id: id(2), sha: shas[id(2)]}]}
  end

  test "K26-AC10 a v1 shard is a normal shard, and IDs compare without case", %{tmp_dir: root} do
    app = app!(root)
    newer = String.downcase(id(2, "V1"))
    shas = checkpoints!(app, [{newer, []}])
    commit!(app, "feat: x\n\nRefs #7\n\nEntire-Checkpoint: #{id(2, "v1")}")

    assert Git.refs(app) == {:ok, [%{id: id(2, "V1"), sha: shas[newer]}]}
    assert {:ok, [%{checkpoints: [found], message: message}]} = Git.commits(app)
    assert found == id(2, "V1")
    assert message =~ "Refs #7"
  end

  test "reads the trailers of all branches, remotes, and tags, but not of the old format",
       %{tmp_dir: root} do
    app = app!(root)

    places = [
      {1, "refs/heads/other"},
      {2, "refs/remotes/origin/x"},
      {3, "refs/tags/t"},
      {4, "refs/heads/entire/checkpoints/v1"},
      {5, "refs/remotes/origin/entire/checkpoints/v1"},
      {6, "refs/stash"}
    ]

    for {number, place} <- places do
      tree = git!(app, ["rev-parse", "HEAD^{tree}"])
      message = "one\n\nEntire-Checkpoint: #{id(number)}"
      git!(app, ["update-ref", place, git!(app, ["commit-tree", tree, "-m", message])])
    end

    commit!(app, "two\n\nEntire-Checkpoint: #{id(7)}\nEntire-Checkpoint: #{id(8)}")
    commit!(app, "three\n\nEntire-Checkpoint: $(touch x)")

    {:ok, commits} = Git.commits(app)

    assert commits |> Enum.map(& &1.checkpoints) |> Enum.sort() ==
             [[id(1)], [id(2)], [id(3)], [id(7), id(8)]]

    assert Enum.all?(commits, &(&1.sha =~ ~r/\A[0-9a-f]{40}\z/ and is_struct(&1.time, DateTime)))
  end

  test "a repository without a commit gives an empty result", %{tmp_dir: root} do
    git!(root, ["init", "-q"])
    assert Git.refs(root) == {:ok, []}
    assert Git.commits(root) == {:ok, []}
    assert Git.remotes(root) == {:ok, %{}}
  end

  test "reads objects with newlines, with zero bytes, without text, and large ones",
       %{tmp_dir: root} do
    app = app!(root)
    large = String.duplicate("0123456789\n", 50_000)
    files = %{"a" => "\n\none missing\n\0two\0\n", "b" => "", "c d" => large, "e" => "end"}
    sha = checkpoint!(app, id(1), [], files: files)[id(1)]

    assert {:ok, listed} = Git.files(app, sha)
    assert Map.keys(listed) == ["a", "b", "c d", "e", "metadata.json"]

    assert {:ok, read} =
             Git.objects(app, fn git ->
               for {path, _} <- files, name <- [listed[path], "#{sha}:#{path}"] do
                 {:ok, text} = whole(git, name)
                 {path, text}
               end
             end)

    assert Enum.uniq(read) == Enum.to_list(files)
  end

  test "an object that is absent, or that is a folder, does not stop the read", %{tmp_dir: root} do
    app = app!(root)
    sha = checkpoint!(app, id(1), [%{id: "s"}])[id(1)]

    assert Git.objects(app, fn git ->
             [
               whole(git, String.duplicate("0", 40)),
               whole(git, sha <> ":no such file"),
               whole(git, sha <> ":0"),
               whole(git, sha <> ":0/full.jsonl")
             ]
           end) ==
             {:ok,
              [
                {:error, :missing},
                {:error, :missing},
                {:error, :broken},
                {:ok, line(%{"type" => "user"})}
              ]}
  end

  test "K26-AC21 a read changes nothing, and leaves no process and no message", %{tmp_dir: root} do
    app = app!(root)
    sha = checkpoint!(app, id(1), [%{id: "s"}])[id(1)]
    git!(app, ["tag", "one"])
    git!(app, ["update-ref", "refs/remotes/origin/main", "main"])
    commit!(app, "two\n\nEntire-Checkpoint: #{id(1)}")
    before = snapshot(app)

    {:ok, [_]} = Git.refs(app)
    {:ok, [_]} = Git.commits(app)
    {:ok, %{}} = Git.files(app, sha)
    {:ok, {:ok, _}} = Git.objects(app, &whole(&1, sha <> ":metadata.json"))

    assert snapshot(app) == before
    refute_received _
    assert {:links, []} = Process.info(self(), :links)
  end

  test "K26-AC22 a partial clone says that an object is absent, and fetches nothing",
       %{tmp_dir: root} do
    app = app!(root)
    git!(app, ["config", "uploadpack.allowFilter", "true"])
    checkpoint!(app, id(1), [%{id: "s"}])
    clone = Path.join(root, "clone")
    git!(root, ["clone", "-q", "--no-checkout", "--filter=blob:none", "file://" <> app, clone])
    git!(clone, ["fetch", "-q", "origin", "refs/entire/*:refs/entire/*"])
    before = snapshot(clone)

    {:ok, [%{sha: sha}]} = Git.refs(clone)
    {:ok, files} = Git.files(clone, sha)
    object = files["0/full.jsonl"]

    assert Git.objects(clone, &whole(&1, object)) == {:ok, {:error, :missing}}
    assert snapshot(clone) == before

    # Without the options, Git gets the object from the server. So the test proves something.
    assert git!(clone, ["cat-file", "blob", object]) =~ "user"
    assert Git.objects(clone, &whole(&1, object)) == {:ok, {:ok, line(%{"type" => "user"})}}
  end

  test "an error and the time limit give only their kind", %{tmp_dir: root} do
    nothing = Path.join(root, "nothing")
    assert Git.refs(nothing) == {:error, :git}
    assert Git.objects(nothing, fn _ -> :never end) == {:error, :git}

    app = app!(root)
    assert Git.refs(app, timeout: 0) == {:error, :timeout}
    assert Git.objects(app, &whole(&1, "HEAD:file.txt"), timeout: 0) == {:error, :timeout}
    refute_received _
  end
end
