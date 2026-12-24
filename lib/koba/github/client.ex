defmodule Koba.GitHub.Client do
  @moduledoc """
  Reads one repository with one fixed GraphQL query.

  This module has no function that writes (K1-AC3). GraphQL sends a read as a
  POST request, so the method alone does not show that a request is a read.
  """

  alias Koba.Tickets.Issue

  @query """
  query($owner: String!, $name: String!, $after: String) {
    repository(owner: $owner, name: $name) {
      refs(refPrefix: "refs/tags/", first: 100, orderBy: {field: TAG_COMMIT_DATE, direction: DESC}) {
        nodes { name }
      }
      issues(first: 50, after: $after, states: OPEN, orderBy: {field: CREATED_AT, direction: ASC}) {
        pageInfo { hasNextPage endCursor }
        nodes {
          number title url createdAt body
          issueType { name }
          labels(first: 20) { nodes { name } }
          projectItems(first: 1) {
            nodes { fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { name updatedAt } } }
          }
          comments(last: 10) { nodes { body url createdAt } }
        }
      }
    }
  }
  """

  @spec read(String.t(), keyword()) ::
          {:ok, %{issues: [Issue.t()], tags: [String.t()]}} | {:error, term()}
  def read(repository, options \\ []) do
    [owner, name] = String.split(repository, "/")
    {token, options} = Keyword.pop_lazy(options, :token, &token/0)

    request =
      Req.new(
        [
          url: "https://api.github.com/graphql",
          auth: {:bearer, token},
          user_agent: "koba",
          receive_timeout: 20_000
        ] ++ options
      )

    pages(request, %{owner: owner, name: name, after: nil}, [])
  end

  defp pages(request, variables, issues) do
    with {:ok, repository} <- post(request, variables) do
      page = repository["issues"]
      issues = issues ++ Enum.map(page["nodes"], &issue/1)

      if page["pageInfo"]["hasNextPage"],
        do: pages(request, %{variables | after: page["pageInfo"]["endCursor"]}, issues),
        else: {:ok, %{issues: issues, tags: Enum.map(repository["refs"]["nodes"], & &1["name"])}}
    end
  end

  defp post(request, variables) do
    case Req.post(request, json: %{query: @query, variables: variables}) do
      {:ok, %{status: 200, body: %{"errors" => errors}}} ->
        {:error, {:graphql, Enum.map(errors, & &1["message"])}}

      {:ok, %{status: 200, body: %{"data" => %{"repository" => %{} = repository}}}} ->
        {:ok, repository}

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, error} ->
        {:error, {:request, Exception.message(error)}}
    end
  end

  defp issue(node) do
    {board_status, board_status_at} = board_status(node["projectItems"]["nodes"])

    %Issue{
      number: node["number"],
      title: node["title"],
      url: node["url"],
      created_at: time(node["createdAt"]),
      body: node["body"],
      type: node["issueType"]["name"],
      labels: Enum.map(node["labels"]["nodes"], & &1["name"]),
      board_status: board_status,
      board_status_at: board_status_at,
      comments:
        for comment <- node["comments"]["nodes"] do
          %{body: comment["body"], url: comment["url"], created_at: time(comment["createdAt"])}
        end
    }
  end

  defp board_status([%{"fieldValueByName" => %{"name" => name, "updatedAt" => at}} | _]),
    do: {name, time(at)}

  defp board_status(_), do: {nil, nil}

  defp time(text) do
    {:ok, time, 0} = DateTime.from_iso8601(text)
    time
  end

  # The token stays in memory. Koba does not write it to a file or a log.
  defp token do
    with nil <- System.get_env("GITHUB_TOKEN"),
         {token, 0} <- System.cmd("gh", ["auth", "token"]) do
      String.trim(token)
    else
      token when is_binary(token) -> token
      {_output, status} -> raise "gh auth token failed with exit code #{status}"
    end
  end
end
