defmodule Koba.ApplicationTest do
  use ExUnit.Case, async: true

  test "the repo starts before Jido, and the readers start last" do
    ids = Enum.map(Koba.Application.children(true), &Supervisor.child_spec(&1, []).id)
    position = fn id -> Enum.find_index(ids, &(&1 == id)) end

    assert position.(Koba.Repo) < position.(Koba.Jido)
    assert position.(Koba.Jido) < position.(KobaWeb.Endpoint)

    assert Enum.take(ids, -11) == [
             Koba.Work.Programs,
             Koba.Tasks.Supervisor,
             Koba.Tasks.Watcher,
             Koba.Work.Server,
             Koba.Observer.Poller,
             Koba.Cleanup.Poller,
             Koba.Pulls.Poller,
             Koba.Tasks.CatalogPoller,
             Koba.Sessions.Readers,
             Koba.Sessions.Poller,
             Koba.Workspace.Poller
           ]
  end
end
