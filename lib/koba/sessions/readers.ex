defmodule Koba.Sessions.Readers do
  @moduledoc """
  The open sessions: at most two, each in its own `Koba.Sessions.Reader`. A session that no page
  shows gives its place to a new one.
  """
  use Supervisor

  alias Koba.Sessions.Reader

  @limit 2
  @registry Koba.Sessions.ReaderRegistry
  @readers Koba.Sessions.ReaderSupervisor

  def start_link(_options), do: Supervisor.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    children = [
      {Registry, keys: :unique, name: @registry},
      {DynamicSupervisor, name: @readers, max_children: @limit}
    ]

    Supervisor.init(children, strategy: :one_for_all)
  end

  def limit, do: @limit

  @doc """
  Opens the newest transcript of a session for the calling process, which then gets
  `{:reader, pid, {:ok, about} | {:error, kind}}`. `:busy` means that the limit is reached.
  """
  def open(session) do
    # Another commit is another transcript. A page keeps its own until it opens the new one.
    key = {session.id, session.sha}

    with {:ok, reader} <- find(key, session) do
      Reader.join(reader)
      {:ok, reader}
    end
  end

  # At the limit, the supervisor does not say that the session is already open.
  defp find(key, session) do
    case Registry.lookup(@registry, key) do
      [{reader, _}] ->
        {:ok, reader}

      [] ->
        # A report of the supervisor could show the title.
        start(
          {Reader, session: %{session | title: nil}, name: {:via, Registry, {@registry, key}}}
        )
    end
  end

  defp start(child) do
    with {:error, :max_children} <- start_child(child) do
      for {_, reader, _, _} <- DynamicSupervisor.which_children(@readers),
          is_pid(reader) and Reader.unused?(reader),
          do: DynamicSupervisor.terminate_child(@readers, reader)

      with {:error, :max_children} <- start_child(child), do: {:error, :busy}
    end
  end

  defp start_child(child) do
    with {:error, {:already_started, reader}} <- DynamicSupervisor.start_child(@readers, child),
         do: {:ok, reader}
  end
end
