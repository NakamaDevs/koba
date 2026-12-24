defmodule Koba.TrackersTest do
  use ExUnit.Case, async: true

  alias Koba.{Config, Trackers}
  alias Koba.Tickets.Issue

  defp config do
    project = %{"id" => "shared", "name" => "Shared"}

    {:ok, config} =
      Config.normalize(%{
        "schema_version" => 1,
        "repositories" => [
          %{"repository" => "Example/app", "linear_projects" => [project]},
          %{
            "repository" => "Example/server",
            "github_issues" => false,
            "linear_projects" => [project, %{"id" => "own", "name" => "Own"}]
          }
        ]
      })

    config
  end

  defp issue(number, aliases \\ []),
    do: %Issue{
      number: number,
      aliases: aliases,
      title: "T",
      url: "u",
      created_at: ~U[2026-12-14 08:00:00Z]
    }

  defp found(number, project, pulls \\ [], aliases \\ []),
    do: %{issue: issue(number, aliases), project: project, pulls: pulls}

  defp numbers(by_repository, name),
    do: by_repository |> Map.get(name, []) |> Enum.map(& &1.number)

  test "an issue of a shared project goes to the repositories that work on it" do
    issues = [
      found("APP-1", "shared"),
      found("APP-2", "shared", ["example/server"]),
      found("APP-3", "shared", ["example/app"]),
      found("APP-4", "own", ["example/app"]),
      found("APP-5", "shared", ["stranger/other"]),
      found("APP-6", "shared", [], ["OLD-6"]),
      found("APP-7", nil),
      found("APP-8", "unlisted")
    ]

    work = %{"example/server" => %{"APP-3" => [%{}], "OLD-6" => [%{}], "APP-7" => [%{}]}}
    by_repository = Trackers.assign(issues, config(), work)

    assert numbers(by_repository, "example/app") == ~w(APP-1 APP-3 APP-5)
    assert numbers(by_repository, "example/server") == ~w(APP-2 APP-3 APP-4 APP-6 APP-7)
  end

  test "K7-AC1 a repository has the tickets of both trackers" do
    github = fn _ -> {:ok, %{issues: [issue(7)], tags: ["v1"]}} end
    linear = {:ok, %{"example/app" => [issue("APP-1")], "example/server" => [issue("APP-2")]}}

    assert {:ok, %{issues: [%{number: 7}, %{number: "APP-1"}], tags: ["v1"]}} =
             Trackers.read("Example/app", config(), linear, github)

    # The file says that its GitHub issues are not tickets.
    assert {:ok, %{issues: [%{number: "APP-2"}], tags: ["v1"]}} =
             Trackers.read("Example/server", config(), linear, github)
  end

  test "an error of Linear keeps the last tickets, but K7-AC6 a missing key does not stop GitHub" do
    github = fn _ -> {:ok, %{issues: [issue(7)], tags: []}} end
    down = {:error, {:http, 500}}
    assert Trackers.read("Example/app", config(), down, github) == down

    assert {:ok, %{issues: [%{number: 7}]}} =
             Trackers.read("Example/none", config(), down, github)

    assert {:ok, %{issues: [%{number: 7}]}} =
             Trackers.read("Example/app", config(), {:error, :no_linear_key}, github)
  end
end
