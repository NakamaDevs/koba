defmodule KobaWeb.TranscriptControllerTest do
  use KobaWeb.ConnCase, async: false

  import Koba.CheckpointFixture, except: [line: 1]
  import Koba.GitFixture
  import Koba.SessionFixture
  import Koba.TranscriptFixture, only: [human: 2, text: 1]

  @moduletag :tmp_dir

  setup %{conn: conn, tmp_dir: root}, do: %{conn: %{conn | host: "localhost"}, app: app!(root)}

  test "K26-AC6 and K26-AC21 the file has the bytes of all parts, and Git has no change",
       context do
    [one, two, three] = for n <- 1..3, do: text([human("Prompt #{n} é", n)])

    # The first part has no newline at its end, and the last one has a broken line.
    checkpoint!(context.app, id(1), [
      %{id: "secret-id", transcript: [String.trim(one), two, three <> "{broken"]}
    ])

    session = index!()["secret-id"]
    before = snapshot(context.app)
    conn = get(context.conn, ~p"/sessions/#{session.id}/transcript")

    assert response(conn, 200) == one <> two <> three <> "{broken"
    assert get_resp_header(conn, "cache-control") == ["no-store"]

    assert get_resp_header(conn, "content-disposition") ==
             [~s(attachment; filename="session-#{session.id}.jsonl")]

    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    assert snapshot(context.app) == before
  end

  test "an error gives no file", context do
    checkpoint!(context.app, id(1), [%{id: "a"}])
    session = index!()["a"]
    git!(context.app, ["update-ref", "-d", ref(id(1))])
    git!(context.app, ~w(reflog expire --expire=now --all))
    git!(context.app, ~w(gc -q --prune=now))

    conn = get(context.conn, ~p"/sessions/#{session.id}/transcript")
    assert response(conn, 404) =~ "cannot read"
    assert get_resp_header(conn, "content-disposition") == []

    for id <- ["0", "x", "99999999999999999999"],
        do: assert(context.conn |> get("/sessions/#{id}/transcript") |> response(404))
  end

  test "K26-AC19 another device gets no file", context do
    checkpoint!(context.app, id(1), [%{id: "a", transcript: text([human("unique-word", 1)])}])
    path = ~p"/sessions/#{index!()["a"].id}/transcript"

    for conn <- [
          put_req_header(context.conn, "x-forwarded-for", "100.64.0.9"),
          %{context.conn | host: "evil.example"},
          %{context.conn | remote_ip: {100, 64, 0, 9}}
        ],
        do: refute(conn |> get(path) |> response(403) =~ "unique-word")
  end
end
