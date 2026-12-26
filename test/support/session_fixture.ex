defmodule Koba.SessionFixture do
  @moduledoc "A synthetic workspace with an index of its sessions, for a test that opens a session."

  import Koba.GitFixture

  alias Koba.{Repo, Sessions}

  @doc "Makes `Example/app` in `root`, and tells Koba that it is the only repository there."
  def app!(root) do
    old = Application.fetch_env!(:koba, :workspace)
    Application.put_env(:koba, :workspace, root)
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:koba, :workspace, old) end)

    Repo.insert!(
      %Koba.Workspace.Read{
        id: 1,
        local: %{
          "repositories" => [%{"path" => "app", "repository" => "Example/app"}],
          "tickets" => %{}
        }
      },
      on_conflict: :replace_all,
      conflict_target: :id
    )

    repository!(Path.join(root, "app"), "git@github.com:Example/app.git")
  end

  @doc "Reads the index, and gives the sessions by the ID that the agent gave them."
  def index! do
    {:ok, _} = Sessions.observe(Koba.Workspace.folders())
    {:ok, _} = Sessions.read_titles(Koba.Workspace.folders())
    Map.new(Sessions.list(nil, 100), &{&1.session, &1})
  end
end
