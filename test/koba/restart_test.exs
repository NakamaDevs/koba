defmodule Koba.RestartTest do
  # These tests use committed writes, not the sandbox. A stop of the Jido
  # instance can end a process during a query, and that closes the one shared
  # sandbox connection. Committed writes also prove more about a restart.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Koba.{Observer, Repo}
  alias Koba.Tickets.{Issue, Store}

  @repository "restart/repo"
  @since ~U[2026-12-15 11:12:00Z]

  setup do
    Sandbox.mode(Repo, :auto)
    clean()

    on_exit(fn ->
      clean()
      Sandbox.mode(Repo, :manual)
    end)

    start_supervised!(Koba.Jido)
    :ok
  end

  defp clean do
    Repo.delete_all("jido_persistence_records")
    Repo.delete_all("repository_reads")
  end

  defp restart do
    old = Process.whereis(Koba.Jido)
    :ok = stop_supervised(Koba.Jido)
    refute Process.alive?(old)
    start_supervised!(Koba.Jido)
  end

  test "K1-AC4 the state and the start date survive a restart" do
    issue = %Issue{
      number: 1,
      title: "Synthetic",
      url: "https://example.test/issues/1",
      created_at: ~U[2026-12-14 08:00:00Z],
      board_status: "In Progress",
      comments: [
        %{
          body: "Mobile 0.7.1 is released. It stays open until the owner confirms.",
          url: "https://example.test/issues/1#c1",
          created_at: @since
        }
      ]
    }

    read = fn _ -> {:ok, %{issues: [issue], tags: ["mobile-v0.7.1"]}} end
    assert :ok = Observer.observe(@repository, read)
    before = Observer.report(@repository)

    restart()

    assert {:ok, %{finding: saved}} = Store.fetch(@repository, 1)
    assert saved.state == :accepting
    assert saved.since == @since
    assert Observer.report(@repository) == before

    # The restored agent accepts new work.
    assert :ok = Observer.observe(@repository, read)
  end
end
