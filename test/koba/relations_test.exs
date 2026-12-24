defmodule Koba.RelationsTest do
  use ExUnit.Case, async: true

  alias Koba.{Config, Relations}

  defp row(path, parent, repository, submodule? \\ false),
    do: %{path: path, parent: parent, repository: repository, submodule?: submodule?}

  test "K7-AC5 groups the repositories that have a relation" do
    project = %{"id" => "p", "name" => "Shared"}

    {:ok, config} =
      Config.normalize(%{
        "schema_version" => 1,
        "repositories" => [
          %{
            "repository" => "Example/app",
            "related" => [%{"repository" => "example/server", "why" => "API"}]
          },
          %{"repository" => "Example/server", "linear_projects" => [project]},
          %{"repository" => "Example/worker", "linear_projects" => [project]},
          %{"repository" => "Example/tool"}
        ]
      })

    rows = [
      row(".", nil, "Example/root"),
      row("client", ".", "Client/app"),
      row("client/a", "client", "Client/a", true),
      row("tool", ".", "Example/tool"),
      row("tool/lib", "tool", "Other/lib", true)
    ]

    assert [large, small, client] = Relations.groups(rows, config)
    # The repository with the most relations is in the center, thus first.
    assert Enum.map(large.nodes, & &1.name) == ["Example/server", "Example/app", "Example/worker"]

    assert large.edges == [
             %{from: "Example/app", to: "Example/server", kind: :related, why: "API"},
             %{from: "Example/server", to: "Example/worker", kind: :project, why: "Shared"}
           ]

    assert small.edges == [
             %{from: "Example/tool", to: "Other/lib", kind: :submodule, why: "tool/lib"}
           ]

    assert hd(client.nodes).name == "Client/app"
    points = Enum.map(large.nodes ++ small.nodes, &{&1.x, &1.y})
    assert Enum.all?(points, fn {x, y} -> x in 0..1000 and y >= 0 end)
    assert large.nodes |> Enum.map(&{&1.x, &1.y}) |> Enum.uniq() |> length() == 3
  end
end
