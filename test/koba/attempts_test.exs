defmodule Koba.AttemptsTest do
  use Koba.DataCase, async: true

  alias Koba.Repo
  alias Koba.Work.{Attempts, Run}

  setup do
    now = DateTime.utc_now(:second)
    id = Ecto.UUID.generate()

    # As a row from before the update, without a mode.
    Repo.insert_all("work_runs", [
      %{
        id: Ecto.UUID.dump!(id),
        repository: "example/repo",
        number: "7",
        title: "Synthetic",
        place: "headless",
        clone: "repo",
        folder: ".worktrees/GH-7",
        branch: "feat/GH-7",
        state: "working",
        started_at: now,
        changed_at: now
      }
    ])

    %{run: Repo.get(Run, id)}
  end

  test "K23-AC2 two processes with the same news start one attempt", %{run: run} do
    assert {:ok, first} = Attempts.start(run, [], 7, "claude")
    assert Attempts.start(run, [], 7, "claude") == {:error, :exists}
    assert Attempts.start(run, [], 8, "program") == {:error, :exists}

    assert {:ok, second} = Attempts.start(run, [first], 7, "claude")
    assert {second.attempt, second.position} == {2, 2}
    assert Enum.map(Attempts.list(run), & &1.id) == [first.id, second.id]
  end

  test "K23-AC22 only the newest attempts that are not old count", %{run: run} do
    for step <- [6, 7, 8, 9],
        do: {:ok, _} = Attempts.start(run, Attempts.list(run), step, "claude")

    :ok = Attempts.go_back(run, 7)
    assert run |> Attempts.list() |> Attempts.valid() |> Map.keys() == [6]

    {:ok, again} = Attempts.start(run, Attempts.list(run), 7, "claude")
    valid = run |> Attempts.list() |> Attempts.valid()
    assert Map.keys(valid) == [6, 7]
    assert valid[7].id == again.id and again.attempt == 2
  end
end
