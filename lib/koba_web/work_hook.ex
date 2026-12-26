defmodule KobaWeb.WorkHook do
  @moduledoc """
  The agents on each page: `@work` has the active ones and the open form, and this module
  handles the events with `work-` in their name.
  """
  use KobaWeb, :verified_routes

  import Phoenix.Component, only: [assign: 2, assign: 3]
  import Phoenix.LiveView

  alias Koba.{Board, Work}

  def on_mount(:default, _params, session, socket) do
    if connected?(socket), do: Work.subscribe()

    work = %{
      allowed?: session["may_act"] == true,
      active: Work.active(),
      asking: Work.asking(),
      start: nil,
      servers: nil,
      screens: %{}
    }

    {:cont,
     socket
     |> assign(work: work)
     |> attach_hook(:work_events, :handle_event, &event/3)
     |> attach_hook(:work_info, :handle_info, &info/2)}
  end

  @doc "Reads the servers without a wait of the page."
  def load_servers(socket) do
    page = self()

    Task.Supervisor.start_child(Koba.Work.Programs, fn ->
      send(page, {:work_servers, Work.servers()})
    end)

    socket
  end

  defp info(:work_changed, socket), do: {:halt, changed(socket)}

  defp info({:work_servers, servers}, socket), do: {:halt, put(socket, servers: servers)}

  defp info({:work_screen, id, screen}, socket),
    do: {:halt, put(socket, screens: Map.put(socket.assigns.work.screens, id, screen))}

  defp info(_message, socket), do: {:cont, socket}

  defp changed(socket) do
    socket = put(socket, active: Work.active(), asking: Work.asking())

    socket =
      if ticket = socket.assigns[:ticket],
        do:
          socket
          |> load_runs(ticket)
          |> show_question(),
        else: socket

    if socket.assigns[:last_runs], do: assign(socket, :last_runs, Work.last()), else: socket
  end

  defp event("work-" <> _, _params, %{assigns: %{work: %{allowed?: false}}} = socket),
    do:
      {:halt,
       put_flash(
         socket,
         :error,
         "Koba does not know you, so it starts nothing. Open it on this computer, or sign in to Tailscale as a person."
       )}

  defp event("work-open", %{"repository" => repository, "number" => number}, socket) do
    number = if number =~ ~r/\A\d+\z/, do: String.to_integer(number), else: number

    case Board.ticket(repository, number) do
      {:ok, ticket} ->
        setting = Work.setting()

        form = %{
          "place" => setting.place,
          "server" => setting.server || "",
          # The later steps need what the earlier ones found, also when Git shows more.
          "step" => "1",
          "kind" => "feat",
          "text" => ""
        }

        start = %{ticket: ticket, form: form, error: nil, unchecked?: Work.unchecked?(ticket)}
        {:halt, socket |> put(start: start) |> load_servers()}

      _ ->
        {:halt, put_flash(socket, :error, "Ticket not found")}
    end
  end

  defp event("work-change", %{"start" => form}, %{assigns: %{work: %{start: %{}}}} = socket) do
    start = socket.assigns.work.start
    {:halt, put(socket, start: %{start | form: Map.merge(start.form, form), error: nil})}
  end

  defp event("work-close", _params, socket), do: {:halt, put(socket, start: nil)}

  defp event("work-start", %{"start" => form}, %{assigns: %{work: %{start: %{}}}} = socket) do
    start = socket.assigns.work.start

    case Work.start(start.ticket, Map.put(form, "mode", "steps")) do
      {:ok, run} ->
        {:halt,
         socket
         |> put(start: nil)
         |> put_flash(:info, "Koba starts the steps in #{run.folder}")
         |> push_navigate(to: "/tickets/#{run.repository}/#{run.number}")}

      {:error, message} ->
        form = Map.merge(start.form, form)
        {:halt, put(socket, start: %{start | form: form, error: message})}
    end
  end

  defp event("work-say", %{"run" => id} = params, socket),
    do: done(socket, Work.say(Work.get(id), params["step"], params["text"]), "Sent to the agent")

  # The button that had the focus goes away or turns off, so the server says where the focus goes.
  defp event("work-answer", %{"question" => id, "answer" => answer} = params, socket) do
    case Work.answer(id, answer) do
      :ok ->
        # The callout goes away in this same change. A later one moves the card, and the browser
        # then drops the focus.
        {:halt, socket |> clear_flash(:error) |> changed() |> focus_next()}

      {:ok, :selected} ->
        {:halt, socket |> clear_flash(:error) |> focus(params["button"] || "decision")}

      error ->
        # The question can be gone, because another page was first.
        {:halt, socket |> changed() |> error(error) |> focus(params["button"] || "decision")}
    end
  end

  defp event("work-accept", %{"id" => id}, socket) do
    result = Work.accept(Work.get(id))
    socket = if result == :ok, do: clear_flash(socket, :error), else: error(socket, result)
    {:halt, socket |> changed() |> focus_next()}
  end

  # Only what a question in a terminal needs.
  defp event("work-key", %{"id" => id, "key" => key}, socket)
       when key in ~w(1 2 3 4 up down enter escape) do
    run = Work.get(id)
    result = Work.key(run, key)
    if result == :ok, do: screen(run, 700)
    {:halt, error(socket, result)}
  end

  defp event("work-trust", %{"id" => id}, socket) do
    socket = put(socket, screens: Map.delete(socket.assigns.work.screens, id))
    done(socket, Work.trust(Work.get(id)), "The agent starts")
  end

  defp event("work-screen", %{"id" => id}, socket) do
    screen(Work.get(id), 0)
    {:halt, socket}
  end

  defp event("work-hide", %{"id" => id}, socket),
    do: {:halt, put(socket, screens: Map.delete(socket.assigns.work.screens, id))}

  defp event("work-show", %{"id" => id}, socket),
    do: done(socket, Work.Rex.show(Work.get(id)), "The Rex app shows the session")

  defp event("work-stop", %{"id" => id}, socket),
    do: done(socket, Work.stop(Work.get(id)), "The agent stopped. Its worktree is still there.")

  defp event("work-push", %{"id" => id, "allow" => allow}, socket) do
    :ok = Work.allow_push(Work.get(id), allow == "true")
    {:halt, socket}
  end

  defp event(_name, _params, socket), do: {:cont, socket}

  @doc "The agents of the ticket on the page, and the steps of the newest one."
  def load_runs(socket, ticket) do
    runs = Work.runs(ticket.repository, ticket.number)
    assign(socket, runs: runs, story: Work.Story.read(List.first(runs)))
  end

  # In a run with steps, each answer counts at once, and another question can stay.
  defp focus_next(socket) do
    open? = match?(%{questions: [_ | _]}, socket.assigns[:story])
    focus(socket, if(open?, do: "decision", else: "agent-state"))
  end

  @doc "Shows the terminal when it has a question."
  def show_question(socket) do
    with [%{place: "rex", state: "asks"} = run | _] <- socket.assigns.runs,
         true <- connected?(socket) and socket.assigns.work.allowed?,
         false <- is_map_key(socket.assigns.work.screens, run.id),
         do: screen(run, 0)

    socket
  end

  defp screen(run, wait) do
    page = self()

    Task.Supervisor.start_child(Koba.Work.Programs, fn ->
      Process.sleep(wait)

      text =
        case Work.Rex.screen(run) do
          {:ok, text} -> text
          {:error, message} -> message
        end

      send(page, {:work_screen, run.id, text})
    end)
  end

  defp focus(socket, id), do: push_event(socket, "focus-on", %{id: id})

  defp done(socket, :ok, text), do: {:halt, put_flash(socket, :info, text)}
  defp done(socket, error, _text), do: {:halt, error(socket, error)}

  defp error(socket, {:error, message}), do: put_flash(socket, :error, message)
  defp error(socket, _), do: socket

  defp put(socket, changes),
    do: assign(socket, :work, Map.merge(socket.assigns.work, Map.new(changes)))
end
