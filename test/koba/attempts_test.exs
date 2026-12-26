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

  test "K23-AC26 a run from before the update keeps its one conversation", %{run: run} do
    assert run.mode == "single"
    assert Attempts.list(run) == []
  end

  test "K23-AC2 an attempt cannot exist two times", %{run: run} do
    assert {:ok, first} = Attempts.start(run, 7, "claude")
    assert {:ok, second} = Attempts.start(run, 7, "claude")
    assert {first.attempt, second.attempt} == {1, 2}
    assert Attempts.insert(run, 7, 2, "claude") == {:error, :exists}
    assert length(Attempts.list(run)) == 2
  end

  test "K23-AC22 only the newest attempts that are not old count", %{run: run} do
    for step <- [6, 7, 8, 9], do: {:ok, _} = Attempts.start(run, step, "claude")
    :ok = Attempts.go_back(run, 7)
    assert run |> Attempts.list() |> Attempts.valid() |> Map.keys() == [6]

    {:ok, again} = Attempts.start(run, 7, "claude")
    valid = run |> Attempts.list() |> Attempts.valid()
    assert Map.keys(valid) == [6, 7]
    assert valid[7].id == again.id and again.attempt == 2
  end
end
