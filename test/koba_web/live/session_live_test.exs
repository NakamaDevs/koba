defmodule KobaWeb.SessionLiveTest do
  use KobaWeb.ConnCase, async: false

  import Koba.CheckpointFixture, except: [line: 1]
  import Koba.GitFixture
  import Koba.SessionFixture
  import Koba.TranscriptFixture
  import Phoenix.LiveViewTest

  alias Koba.Sessions

  @moduletag :tmp_dir

  setup %{conn: conn, tmp_dir: root} do
    app = app!(root)
    start_supervised!(Koba.Sessions.Readers)
    %{conn: %{conn | host: "localhost"}, app: app}
  end

  defp session!(app, records, options \\ []) do
    checkpoint!(app, id(1), [%{id: "a", transcript: text(records)}], options)
    index!()["a"]
  end

  # The reader sends its answer to the page, and then the page has it.
  defp open!(conn, session) do
    {:ok, view, _} = live(conn, ~p"/sessions/#{session.id}")
    %{socket: %{assigns: %{reader: reader}}} = :sys.get_state(view.pid)
    if reader, do: settled(reader)
    render(view)
    view
  end

  defp settled(reader) do
    Koba.Sessions.Reader.join(reader)
    assert_receive {:reader, ^reader, _}, 5000
    Koba.Sessions.Reader.leave(reader)
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
  end

  defp kinds(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#entries > article")
    |> LazyHTML.attribute("data-kind")
  end

  defp filter(view, names) do
    for name <- Koba.Sessions.Filters.all(), do: check(view, name, name in names)
  end

  # As a browser: a checkbox that is off sends no value.
  defp check(view, name, on?) do
    value = if on?, do: %{"value" => "on"}, else: %{}
    render_click(view, "filter", Map.put(value, "name", name))
  end

  test "opens from the list, and an unknown session goes back to it", context do
    session = session!(context.app, [human("The title", 1)])
    {:ok, list, _} = live(context.conn, ~p"/sessions")

    {:ok, view, _} =
      list
      |> element("[data-column=title] a", "The title")
      |> render_click()
      |> follow_redirect(context.conn, ~p"/sessions/#{session.id}")

    assert has_element?(view, "#title", "The title")
    # The browser can send its history to another device.
    assert page_title(view) =~ "Session"
    refute page_title(view) =~ "The title"

    for id <- ["0", "x", "99999999999999999999"] do
      assert {:error, {:live_redirect, %{to: "/sessions"}}} =
               live(context.conn, "/sessions/#{id}")
    end
  end

  test "K26-AC5 and K26-AC17 marks the checkpoints, and jumps to one", context do
    all = for n <- 1..200, do: human("Prompt #{n}", n)

    checkpoints!(
      context.app,
      for {n, lines, start} <- [{1, 20, nil}, {2, 150, 20}, {3, 200, 150}] do
        metadata = %{
          "created_at" => DateTime.to_iso8601(time(lines)),
          "checkpoint_transcript_start" => start,
          "files_touched" => ["lib/file#{n}.ex"]
        }

        {id(n),
         sessions: [%{id: "a", transcript: text(Enum.take(all, lines)), metadata: metadata}]}
      end
    )

    commit!(context.app, "two\n\nEntire-Checkpoint: #{id(3)}")
    head = git!(context.app, ~w(rev-parse --short=7 HEAD))
    view = open!(context.conn, index!()["a"])

    assert length(texts(view, "#jump li")) == 3
    assert length(kinds(view)) == 50
    assert has_element?(view, "#entry-0[data-kind=checkpoint]", "Checkpoint 1")
    refute has_element?(view, "#earlier")

    # The filter of the checkpoints comes on, so that the jump has a target.
    filter(view, ["prompts"])
    refute has_element?(view, "#entry-0")
    view |> element("#jump li:last-child button") |> render_click()
    assert_push_event(view, "focus-on", %{id: "entry-152"})
    assert has_element?(view, "#filter-checkpoints[checked]")
    assert has_element?(view, "#entry-152 [data-commit]", head)
    assert has_element?(view, "#entry-152 [data-files]", "lib/file3.ex")
    assert hd(texts(view, "#entries > article")) =~ "Checkpoint 3"
    assert has_element?(view, "#earlier", "152")

    # The entries stay in their order, and the browser has at most 150.
    for _ <- 1..4,
        do: if(has_element?(view, "#earlier"), do: view |> element("#earlier") |> render_click())

    assert length(kinds(view)) == 150
    assert has_element?(view, "#later", "53")

    order = fn ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#entries > article")
      |> LazyHTML.attribute("id")
      |> Enum.map(&(&1 |> String.replace("entry-", "") |> String.to_integer()))
    end

    assert order.() == Enum.to_list(0..149)
    view |> element("#later") |> render_click()
    assert order.() == Enum.to_list(50..199)
    assert_push_event(view, "focus-on", %{id: "entry-150"})
    assert has_element?(view, "#earlier", "50")
    assert has_element?(view, "#later", "(3)")
  end

  test "K26-AC8 opens a subagent at the position of its call", context do
    inside =
      [user("Look", 1)] ++
        for(n <- 1..60, do: assistant("m#{n}", [say("Inner #{n}")], n + 1)) ++
        [
          assistant("m99", [call("in", "Read", %{"file_path" => "b.ex"})], 70),
          result("in", "inner result", 71)
        ]

    records = records() ++ [assistant("msg_9", [call("other", "Agent", %{})], 30)]
    session = session!(context.app, records, tasks: %{"call_agent" => text(inside)})
    view = open!(context.conn, session)

    [one, two] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#entries > [data-kind=subagent]")
      |> LazyHTML.attribute("id")

    view |> element("##{one}-open") |> render_click()
    render_async(view, 5000)
    assert has_element?(view, "##{one} [data-part=input]", "prompt: Look")
    assert has_element?(view, "##{one} [data-part=subagent] article", "Inner 49")
    refute has_element?(view, "##{one} [data-part=subagent] article", "Inner 50")

    view |> element("##{one} [data-part=subagent] > button", "13 later entries") |> render_click()
    render_async(view, 5000)
    assert has_element?(view, "##{one} [data-part=subagent] article", "Inner 50")
    assert has_element?(view, "##{one} [data-part=subagent] > button", "50 earlier entries")

    view |> element("##{one} [data-part=subagent] [data-kind=tool] > button") |> render_click()
    render_async(view, 5000)
    assert has_element?(view, "##{one} [data-kind=tool] [data-part=result]", "inner result")
    view |> element("##{one} [data-part=subagent] [data-kind=tool] > button") |> render_click()
    render_async(view, 5000)
    refute has_element?(view, "##{one} [data-kind=tool] [data-part=result]")

    view |> element("##{two}-open") |> render_click()
    render_async(view, 5000)
    assert has_element?(view, "##{two} [data-part=subagent]", "not in the checkpoint")

    view |> element("##{one}-open") |> render_click()
    refute has_element?(view, "##{one} [data-part=subagent]")
  end

  test "K26-AC12 says how many lines are not here", context do
    raw =
      text([human("One", 1), %{"type" => "new-type"}]) <> "{broken\n" <> text([human("Two", 2)])

    checkpoint!(context.app, id(1), [%{id: "a", transcript: raw}])
    view = open!(context.conn, index!()["a"])

    assert has_element?(view, "#left-out", "1 not readable, 1 of an unknown type")
    assert length(texts(view, "[data-kind=prompt]")) == 2
    assert has_element?(view, "#redaction", "Redaction can miss secrets")
  end

  test "K26-AC13 hostile text stays text", context do
    hostile =
      ~s|<script>alert(1)</script> <img src="https://evil.example/x" onerror="x"> | <>
        "![a](https://evil.example/y.png) [b](javascript:alert(1))"

    records = [
      human(hostile, 1),
      user("<system-reminder>" <> hostile, 2),
      assistant("m1", [think(hostile), say(hostile)], 3),
      assistant("m2", [call("c1", hostile, %{"command" => hostile, hostile => hostile})], 4),
      result("c1", [say(hostile), image()], 5),
      assistant("m3", [call("c2", "Agent", %{"prompt" => hostile})], 6)
    ]

    checkpoint!(
      context.app,
      id(1),
      [
        %{
          id: "a",
          transcript: text(records),
          metadata: %{"branch" => hostile, "model" => hostile, "files_touched" => [hostile]}
        }
      ],
      tasks: %{"c2" => text([human(hostile, 1)])}
    )

    view = open!(context.conn, index!()["a"])
    filter(view, Koba.Sessions.Filters.all())
    view |> element("#expand") |> render_click()
    view |> element("[data-kind=subagent] > button") |> render_click()
    render_async(view, 5000)

    assert has_element?(view, "[data-part=subagent] [data-kind=prompt]", "<script>")
    assert has_element?(view, "[data-kind=tool] [data-part=result]", "<script>")

    for selector <- ["script", "img", "[onerror]", "a[href^=javascript]", "[src]"],
        do: refute(has_element?(view, "#entries #{selector}"))
  end

  test "K26-AC14 the page has the number of each filter", context do
    view = open!(context.conn, session!(context.app, records()))
    counts = counts()

    for {name, count} <-
          Map.merge(counts.groups, Map.delete(counts, :groups)) |> Map.put(:checkpoints, 1),
        do: assert(has_element?(view, "[data-count=#{name}]", ~r/\A\s*#{count}\s*\z/))

    # 3 prompts, 2 responses with a text, 1 checkpoint, and 1 subagent
    assert has_element?(view, "#shown", "7 entries")
    assert has_element?(view, "#shown", "hide 12")
  end

  test "K26-AC15 the filters start with the default, and I can save another one", context do
    transcript = text(records())
    checkpoint!(context.app, id(1), for(name <- ~w(a b), do: %{id: name, transcript: transcript}))
    sessions = index!()
    view = open!(context.conn, sessions["a"])

    assert view |> kinds() |> Enum.uniq() |> Enum.sort() ==
             ~w(checkpoint prompt response subagent)

    filter(view, ["prompts"])
    assert Enum.uniq(kinds(view)) == ["prompt"]
    # Not saved yet
    assert "response" in kinds(open!(context.conn, sessions["b"]))

    view |> element("#save") |> render_click()
    assert Enum.uniq(kinds(open!(context.conn, sessions["b"]))) == ["prompt"]

    for name <- ["tools" | Koba.Sessions.Filters.all()],
        do:
          assert(has_element?(view, "#filter-#{name}[phx-click=filter][phx-value-name=#{name}]"))

    # The checkbox of the tool calls is for all groups.
    check(view, "prompts", false)
    check(view, "tools", true)
    assert length(kinds(view)) == 7
    assert has_element?(view, "#filter-skills[checked]")
    check(view, "prompts", true)
    check(view, "tools", false)
    assert Enum.uniq(kinds(view)) == ["prompt"]
  end

  test "K26-AC16 the order, the calls, and their content", context do
    more =
      for n <- 1..60,
          do:
            assistant("more#{n}", [call("more#{n}", "Bash", %{"command" => "run #{n}"})], 30 + n)

    view = open!(context.conn, session!(context.app, records() ++ more))
    filter(view, Koba.Sessions.Filters.all())

    assert Enum.take(kinds(view), 7) == ~w(checkpoint prompt runtime response tool tool response)
    refute has_element?(view, "#entries [data-kind=tool] > button[aria-expanded=true]")
    assert has_element?(view, "[data-kind=response] [data-part=thinking]", "I look first")

    call = "#entries > #entry-5"
    assert has_element?(view, call <> " > button", "git status")
    view |> element("#entry-5-open") |> render_click()
    assert has_element?(view, call <> " [data-part=input]", "command: git status")
    assert has_element?(view, call <> " [data-part=result]", "clean")
    assert has_element?(view, call <> " [data-part=image]", "Image, not shown")
    view |> element("#entry-5-open") |> render_click()
    refute has_element?(view, call <> " [data-part=input]")

    view |> element("#expand") |> render_click()
    refute has_element?(view, "#entries > [data-kind=tool] > button[aria-expanded=false]")
    assert has_element?(view, "#entries [data-part=no-result]")
    view |> element("#later") |> render_click()
    refute has_element?(view, "#entries > [data-kind=tool] > button[aria-expanded=false]")
    assert length(kinds(view)) == 100
  end

  test "a result without a text is not the same as no result", context do
    records = [
      assistant("m1", [call("c1", "ToolSearch")], 1),
      result("c1", [%{"type" => "tool_reference", "tool_name" => "x"}], 2)
    ]

    view = open!(context.conn, session!(context.app, records))
    filter(view, Koba.Sessions.Filters.all())
    view |> element("#expand") |> render_click()
    assert has_element?(view, "[data-part=result]", "It has no text")
    refute has_element?(view, "[data-part=no-result]")
    assert has_element?(view, "[data-kind=response] [data-part=empty]", "Only tool calls")
  end

  test "K26-AC18 a ticket opens on GitHub when Koba does not have it", context do
    checkpoint!(context.app, id(1), [%{id: "a", transcript: text([human("One", 1)])}])
    commit!(context.app, "two\n\nRefs #7\n\nEntire-Checkpoint: #{id(1)}")
    view = open!(context.conn, index!()["a"])

    link = "[data-ticket='7'][href='https://github.com/Example/app/issues/7']"
    assert has_element?(view, "#tickets " <> link, "#7")
    assert has_element?(view, "#entry-0 " <> link)
  end

  test "K26-AC22 a missing object gives a message, and a new try", context do
    session = session!(context.app, [human("One", 1)])
    git!(context.app, ["update-ref", "-d", ref(id(1))])
    git!(context.app, ~w(reflog expire --expire=now --all))
    git!(context.app, ~w(gc -q --prune=now))

    view = open!(context.conn, session)
    assert has_element?(view, "#session-error", ~r/not on this computer|cannot read/)

    checkpoint!(context.app, id(1), [%{id: "a", transcript: text([human("One", 1)])}])
    view |> element("#session-error button") |> render_click()
    settled(:sys.get_state(view.pid).socket.assigns.reader)
    assert has_element?(view, "[data-kind=prompt]", "One")
  end

  test "a third session shows a message, and a closed page gives its place", context do
    checkpoint!(
      context.app,
      id(1),
      for(name <- ~w(a b c), do: %{id: name, transcript: text([human("One", 1)])})
    )

    sessions = index!()
    first = open!(context.conn, sessions["a"])
    open!(context.conn, sessions["b"])
    third = open!(context.conn, sessions["c"])
    assert has_element?(third, "#session-error", "2 other sessions are open")

    reader = :sys.get_state(first.pid).socket.assigns.reader

    {:ok, _, _} =
      first |> element("header a", "Sessions") |> render_click() |> follow_redirect(context.conn)

    # The reader has the end of the page before this answer.
    monitor = Process.monitor(first.pid)
    assert_receive {:DOWN, ^monitor, :process, _, _}
    :sys.get_state(reader)

    third |> element("#session-error button") |> render_click()
    settled(:sys.get_state(third.pid).socket.assigns.reader)
    assert has_element?(third, "[data-kind=prompt]", "One")
  end

  test "a newer checkpoint does not change the page, until I read it", context do
    view = open!(context.conn, session!(context.app, [human("One", 1)]))
    {:ok, _} = Sessions.observe(Koba.Workspace.folders())
    refute has_element?(view, "#newer")

    checkpoint!(context.app, id(2), [
      %{id: "a", transcript: text([human("One", 1), human("Two", 2)])}
    ])

    {:ok, _} = Sessions.observe(Koba.Workspace.folders())
    assert has_element?(view, "#newer")
    assert length(texts(view, "[data-kind=prompt]")) == 1

    view |> element("#newer button") |> render_click()
    settled(:sys.get_state(view.pid).socket.assigns.reader)
    refute has_element?(view, "#newer")
    assert length(texts(view, "[data-kind=prompt]")) == 2
  end

  test "K26-AC24 no table has a text of the transcript", context do
    records = [
      human("The title", 1),
      assistant("m1", [think("uniqueword"), say("uniqueword")], 2),
      assistant("m1", [call("c1", "Bash", %{"command" => "uniqueword"})], 3),
      result("c1", "uniqueword", 4)
    ]

    view = open!(context.conn, session!(context.app, records))
    filter(view, Koba.Sessions.Filters.all())
    view |> element("#expand") |> render_click()
    view |> element("#save") |> render_click()
    assert render(view) =~ "uniqueword"

    %{rows: tables} =
      Koba.Repo.query!("select tablename from pg_tables where schemaname = 'public'")

    for [table] <- tables do
      %{rows: [[count]]} =
        Koba.Repo.query!(~s|select count(*) from "#{table}" t where t::text like '%uniqueword%'|)

      assert {table, count} == {table, 0}
    end
  end

  test "K26-AC19 another device gets the refused page", context do
    session = session!(context.app, [human("Private title", 1)])
    conn = put_req_header(context.conn, "x-forwarded-for", "100.64.0.9")
    page = conn |> get(~p"/sessions/#{session.id}") |> html_response(403)
    refute page =~ "Private title"
  end
end
