defmodule KobaWeb.SessionsLiveTest do
  use KobaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Koba.CheckpointFixture, except: [line: 1]
  import Koba.GitFixture
  import Koba.TranscriptFixture, only: [human: 2, text: 1]
  import Phoenix.LiveViewTest

  alias Koba.Sessions

  @moduletag :tmp_dir

  setup %{conn: conn, tmp_dir: root} do
    app = repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
    other = repository!(Path.join(root, "other"), "git@github.com:Example/other.git")

    %{
      conn: %{conn | host: "localhost"},
      app: app,
      other: other,
      folders: [{"Example/app", app}, {"Example/other", other}]
    }
  end

  defp session(id, time, title, metadata \\ %{}) do
    %{
      id: id,
      transcript: text([human(title, 1)]),
      metadata: Map.put(metadata, "created_at", time)
    }
  end

  defp index!(folders) do
    {:ok, _} = Sessions.observe(folders)
    {:ok, _} = Sessions.read_titles(folders)
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  test "K26-AC1 a repository without a sign of Entire is not on the page", context do
    checkpoint!(context.app, id(1), [session("a", "2026-06-20T10:00:00Z", "One")])
    index!(context.folders)
    {:ok, view, _} = live(context.conn, ~p"/sessions")

    assert has_element?(view, "header a", "Sessions")
    assert texts(view, "#sessions [data-column=title]") == ["One"]
    refute render(view) =~ "Example/other"
  end

  test "K26-AC2 groups the sessions by day, and shows one repository", context do
    checkpoints!(context.app, [
      {id(1), sessions: [session("a", "2026-06-20T10:00:00Z", "Oldest")]},
      {id(2), sessions: [session("b", "2026-06-22T10:00:00Z", "Newest")]}
    ])

    checkpoint!(context.other, id(3), [session("c", "2026-06-22T09:59:00Z", "Middle")])
    index!(context.folders)
    {:ok, view, _} = live(context.conn, ~p"/sessions")

    assert texts(view, "#sessions [data-column=title]") == ["Newest", "Middle", "Oldest"]
    assert [new, old] = texts(view, "#sessions h2")
    assert new =~ "2026-06-22" and old =~ "2026-06-20"

    for {column, text} <- [
          agent: "Claude Code",
          model: "claude-test-1",
          time: ":00",
          checkpoints: "1 checkpoint",
          tokens: "4.3k tokens",
          branch: "feat/GH-7-example",
          repository: "Example/app"
        ],
        do: assert(has_element?(view, "#sessions > :first-child [data-column=#{column}]", text))

    view |> form("#repository", repository: "Example/other") |> render_change()
    assert_patch(view, ~p"/sessions?#{[repository: "Example/other"]}")
    assert texts(view, "#sessions [data-column=title]") == ["Middle"]
  end

  test "K26-AC2 more sessions come in pages, and a day has one heading", context do
    checkpoints!(
      context.app,
      for(
        n <- 1..60,
        do:
          {id(n), sessions: [%{id: "s#{n}", metadata: %{"created_at" => "2026-06-20T10:00:00Z"}}]}
      )
    )

    {:ok, _} = Sessions.observe(context.folders)
    {:ok, view, _} = live(context.conn, ~p"/sessions")
    assert length(texts(view, "#sessions article")) == 50

    view |> element("#more") |> render_click()
    assert length(texts(view, "#sessions article")) == 60
    assert [_] = texts(view, "#sessions h2")
    refute has_element?(view, "#more")

    # A new read keeps the rows that are open.
    {:ok, _} = Sessions.observe(context.folders)
    assert length(texts(view, "#sessions article")) == 60
  end

  test "K26-AC3 the title comes later, without a reload", context do
    checkpoints!(context.app, [
      {id(1), sessions: [session("a", "2026-06-20T10:00:00Z", "The title")]},
      {id(2), sessions: [%{id: "b", transcript: nil, paths: %{"compact_transcript" => ""}}]}
    ])

    {:ok, view, _} = live(context.conn, ~p"/sessions")
    assert has_element?(view, "#no-sessions", "did not read")

    {:ok, _} = Sessions.observe(context.folders)
    assert texts(view, "#sessions [data-column=title]") == List.duplicate("Title not read yet", 2)
    assert has_element?(view, "#unread", "2 titles")

    {:ok, _} = Sessions.read_titles(context.folders)

    assert texts(view, "#sessions [data-column=title]") ==
             ["No title: the checkpoint has no transcript", "The title"]

    refute has_element?(view, "#unread")
    refute has_element?(view, "#no-sessions")
  end

  test "K26-AC9 and K26-AC11 say what is not here", context do
    checkpoint!(context.app, id(1), [session("a", "2026-06-20T10:00:00Z", "One")])
    commit!(context.app, "two\n\nEntire-Checkpoint: #{id(2)}")
    git!(context.other, ~w(update-ref refs/heads/entire/checkpoints/v1 HEAD))
    index!(context.folders)
    {:ok, view, _} = live(context.conn, ~p"/sessions")

    absent = "#notice-Example-app [data-notice=absent]"
    assert has_element?(view, absent, "not on this computer")
    assert has_element?(view, absent, id(2))
    assert has_element?(view, "#notice-Example-other [data-notice=legacy]", "does not support")
    refute has_element?(view, "#notice-Example-other [data-notice=no-command]")

    # Open notices would hide the list.
    refute has_element?(view, "#notices > details[open]")
    view |> form("#repository", repository: "Example/other") |> render_change()
    assert has_element?(view, "#notices > details[open]")
  end

  test "K26-AC13 hostile text stays text", context do
    hostile = ~s(<script>alert(1\)</script><img src="https://evil.example/x" onerror="x">)

    checkpoint!(context.app, id(1), [
      session("a", "2026-06-20T10:00:00Z", hostile, %{
        "branch" => hostile,
        "model" => hostile,
        "agent" => hostile
      })
    ])

    {:ok, _} = Sessions.observe(context.folders)
    {:ok, view, _} = live(context.conn, ~p"/sessions")
    refute has_element?(view, "#sessions script")
    refute has_element?(view, "#sessions img")
    refute has_element?(view, "#sessions [onerror]")
    assert has_element?(view, "[data-column=branch]", "<script>")
  end

  test "K26-AC23 shows the fetch command, or none for an address that is not valid", context do
    for {folder, repo} <- [{context.app, "Example/data"}, {context.other, "Example/a;touch x"}] do
      settings = %{
        "strategy_options" => %{"checkpoint_remote" => %{"provider" => "github", "repo" => repo}}
      }

      File.mkdir_p!(Path.join(folder, ".entire"))
      File.write!(Path.join(folder, ".entire/settings.json"), Jason.encode!(settings))
    end

    index!(context.folders)
    {:ok, view, _} = live(context.conn, ~p"/sessions")

    assert has_element?(
             view,
             "#notice-Example-app [data-notice=fetch] pre",
             "git fetch --no-tags git@github.com:Example/data.git"
           )

    assert has_element?(view, "#notice-Example-other [data-notice=no-command]")
    refute has_element?(view, "#notice-Example-other pre")
    refute render(view) =~ "touch x"
    assert git!(context.app, ~w(for-each-ref refs/entire)) == ""
  end

  test "K26-AC19 another device gets the refused page, also from a link in Koba", context do
    checkpoint!(context.app, id(1), [session("a", "2026-06-20T10:00:00Z", "Private title")])
    index!(context.folders)

    conn = put_req_header(context.conn, "x-forwarded-for", "100.64.0.9")
    page = conn |> get(~p"/sessions") |> html_response(403)
    refute page =~ "Private title"
    refute page =~ "Example/app"
    assert page =~ "sessions-refused"

    # The page of another group cannot open this one over its live connection.
    {:ok, home, _} = live(conn, ~p"/tasks")

    capture_log(fn ->
      assert {:error, {:redirect, %{to: to}}} = live_redirect(home, to: ~p"/sessions")
      assert to =~ "/sessions"
    end)
  end
end
