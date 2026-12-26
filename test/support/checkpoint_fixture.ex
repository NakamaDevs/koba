defmodule Koba.CheckpointFixture do
  @moduledoc """
  Makes synthetic Entire checkpoints in a real Git repository. All text and all IDs are invented.

  A session is a map. Only `:id` is necessary:

  - `:transcript`: the text of `full.jsonl`, a list of its parts, or nil for no such file
  - `:compact`: the text of `transcript.jsonl`
  - `:prompt`: the text of `prompt.txt`
  - `:metadata`: fields that replace those of the metadata of the session
  - `:paths`: fields that replace those of `sessions[]`

  A checkpoint has `:sessions`, and also `:shard`, `:metadata`, `:tasks` with
  `%{tool_use_id => text}`, and `:files` with `%{path => text or nil}`. A nil removes a file.
  """

  import Koba.GitFixture

  @doc "An invented ULID. A larger number gives a newer one."
  def id(number, ending \\ "") do
    digits = number |> to_string() |> String.pad_leading(16 - String.length(ending), "0")
    "01K26TEST0" <> digits <> ending
  end

  def checkpoint!(directory, id, sessions, options \\ []) do
    checkpoints!(directory, [{id, [sessions: sessions] ++ options}])
  end

  @doc "Makes many checkpoints with one call of Git. Gives the SHA of each ID."
  def checkpoints!(directory, checkpoints) do
    file = Path.join(System.tmp_dir!(), "koba-import-#{System.unique_integer([:positive])}")
    File.write!(file, for({id, options} <- checkpoints, do: commit(id, options)))

    try do
      {_, 0} =
        System.cmd("sh", [
          "-c",
          ~s(git -C "$1" fast-import --quiet < "$2"),
          "sh",
          directory,
          file
        ])
    after
      File.rm!(file)
    end

    for {id, options} <- checkpoints, into: %{} do
      {id, git!(directory, ["rev-parse", ref(id, options)])}
    end
  end

  def ref(id, options \\ []),
    do: "refs/entire/checkpoints/#{options[:shard] || String.slice(id, -2, 2)}/#{id}"

  @doc "A line of a transcript."
  def line(record), do: Jason.encode!(record) <> "\n"

  @doc "Each file of the Git folder with its content. A read must not change it."
  def snapshot(directory) do
    for file <- Path.wildcard(Path.join(directory, ".git/**"), match_dot: true),
        File.regular?(file),
        into: %{},
        do: {file, :erlang.md5(File.read!(file))}
  end

  defp commit(id, options) do
    files =
      for {path, text} <- files(id, options), text != nil do
        ["M 100644 inline ", path, "\ndata ", to_string(byte_size(text)), "\n", text, "\n"]
      end

    [
      ["commit ", ref(id, options), "\n"],
      "committer Test <test@example.test> 1782000000 +0000\ndata 10\nCheckpoint\n",
      files,
      "\n"
    ]
  end

  defp files(id, options) do
    sessions = Enum.with_index(options[:sessions] || [])

    metadata =
      Map.merge(
        %{
          "checkpoint_id" => id,
          "cli_version" => "0.0.0-test",
          "strategy" => "manual-commit",
          "branch" => "feat/GH-7-example",
          "checkpoints_count" => 1,
          "files_touched" => ["lib/example.ex"],
          "sessions" => Enum.map(sessions, &paths/1)
        },
        options[:metadata] || %{}
      )

    tasks =
      for {call, text} <- options[:tasks] || %{},
          {name, content} <- [
            {"agent-a1.jsonl", text},
            {"task.json", Jason.encode!(%{"tool_use_id" => call, "agent_id" => "a1"})}
          ],
          do: {"tasks/#{call}/#{name}", content}

    [{"metadata.json", Jason.encode!(metadata)} | tasks]
    |> Kernel.++(Enum.flat_map(sessions, &session_files(id, &1)))
    |> Map.new()
    |> Map.merge(options[:files] || %{})
  end

  defp paths({session, index}) do
    Map.merge(
      %{
        "metadata" => "/#{index}/metadata.json",
        "transcript" => "/#{index}/full.jsonl",
        "compact_transcript" => "/#{index}/transcript.jsonl",
        "content_hash" => "/#{index}/content_hash.txt",
        "prompt" => if(session[:prompt], do: "/#{index}/prompt.txt", else: "")
      },
      session[:paths] || %{}
    )
  end

  defp session_files(id, {session, index}) do
    metadata =
      Map.merge(
        %{
          "checkpoint_id" => id,
          "session_id" => session.id,
          "agent" => "Claude Code",
          "model" => "claude-test-1",
          "branch" => "feat/GH-7-example",
          "created_at" => "2026-06-21T10:00:00.123456Z",
          "files_touched" => ["lib/example.ex"],
          "session_token_usage" => %{
            "input_tokens" => 1,
            "output_tokens" => 20,
            "cache_creation_tokens" => 300,
            "cache_read_tokens" => 4000,
            "api_call_count" => 5
          }
        },
        session[:metadata] || %{}
      )

    parts = session |> Map.get(:transcript, line(%{"type" => "user"})) |> List.wrap()

    parts =
      for {text, number} <- Enum.with_index(parts) do
        ending = if number > 0, do: "." <> String.pad_leading("#{number}", 3, "0")
        {"#{index}/full.jsonl#{ending}", text}
      end

    [
      {"#{index}/metadata.json", Jason.encode!(metadata)},
      {"#{index}/transcript.jsonl", session[:compact] || line(%{"type" => "user", "v" => 1})},
      {"#{index}/prompt.txt", session[:prompt]}
      | parts
    ]
  end
end
