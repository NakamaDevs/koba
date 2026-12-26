defmodule Koba.GitHub.Client do
  @moduledoc """
  Reads GitHub with fixed GraphQL queries.

  This module has no function that writes (K1-AC3). GraphQL sends a read as a
  POST request, so the method alone does not show that a request is a read.
  """

  alias Koba.Tickets.Issue

  require Logger

  @board """
  projectItems(first: 1) {
    nodes { fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { name updatedAt } } }
  }
  """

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
          #{@board}
          comments(last: 10) { nodes { body url createdAt } }
        }
      }
    }
  }
  """

  # For a token that has no access to project boards.
  @query_without_board String.replace(@query, @board, "")

  @issue_query """
  query($owner: String!, $name: String!, $number: Int!) {
    repository(owner: $owner, name: $name) {
      issue(number: $number) {
        title url body comments(last: 10) { nodes { body author { login } } }
      }
    }
  }
  """

  @closed_query """
  query($owner: String!, $name: String!, $after: String) {
    repository(owner: $owner, name: $name) {
      issues(first: 100, after: $after, states: CLOSED, orderBy: {field: CREATED_AT, direction: ASC}) {
        pageInfo { hasNextPage endCursor }
        nodes { number title url closedAt }
      }
    }
  }
  """

  # GitHub answers 502 when one page has the history of 100 repositories.
  @repositories_query """
  query($owner: String!, $after: String, $since: GitTimestamp!) {
    repositoryOwner(login: $owner) {
      repositories(first: 25, after: $after, ownerAffiliations: OWNER, orderBy: {field: PUSHED_AT, direction: DESC}) {
        pageInfo { hasNextPage endCursor }
        nodes {
          nameWithOwner url isArchived pushedAt
          issues(states: OPEN) { totalCount }
          pullRequests(states: OPEN) { totalCount }
          defaultBranchRef { target { ... on Commit { history(since: $since) { totalCount } } } }
        }
      }
    }
  }
  """

  # The newest change is first, so a read can stop at the time of the last read.
  @pulls_query """
  query($owner: String!, $name: String!, $after: String, $states: [PullRequestState!], $open: Boolean!) {
    repository(owner: $owner, name: $name) {
      pullRequests(first: 50, after: $after, states: $states, orderBy: {field: UPDATED_AT, direction: DESC}) {
        pageInfo { hasNextPage endCursor }
        nodes {
          number title url isDraft headRefName baseRefName updatedAt mergedAt
          headRefOid isCrossRepository mergeCommit { oid }
          closingIssuesReferences(first: 10) { nodes { number repository { nameWithOwner } } }
          mergeable @include(if: $open)
          reviewDecision @include(if: $open)
          commits(last: 1) @include(if: $open) { nodes { commit { statusCheckRollup { state } } } }
        }
      }
    }
  }
  """

  @statuses_query """
  query($owner: String!, $name: String!) {
    repository(owner: $owner, name: $name) {
      projectsV2(first: 10) {
        nodes { field(name: "Status") { ... on ProjectV2SingleSelectField { options { name } } } }
      }
    }
  }
  """

  @doc "One issue: its title, its text, its address, and its last comments."
  def issue(repository, number, options \\ []) do
    [owner, name] = String.split(repository, "/")
    variables = %{owner: owner, name: name, number: number}

    case post(request(options), @issue_query, variables, "repository") do
      {:ok, %{"issue" => %{} = issue}} ->
        comments =
          for comment <- issue["comments"]["nodes"],
              do: %{author: comment["author"]["login"], body: comment["body"]}

        {:ok,
         %{title: issue["title"], url: issue["url"], body: issue["body"], comments: comments}}

      {:ok, _} ->
        {:error, :not_found}

      error ->
        error
    end
  end

  @doc "The names of the statuses on the boards of a repository."
  @spec statuses(String.t(), keyword()) :: {:ok, [String.t()]} | {:error, term()}
  def statuses(repository, options \\ []) do
    [owner, name] = String.split(repository, "/")
    variables = %{owner: owner, name: name}

    with {:ok, found} <- post(request(options), @statuses_query, variables, "repository") do
      {:ok,
       for(
         %{"field" => %{"options" => options}} <- found["projectsV2"]["nodes"],
         %{"name" => name} <- options,
         uniq: true,
         do: name
       )}
    end
  end

  @spec read(String.t(), keyword()) ::
          {:ok, %{issues: [Issue.t()], tags: [String.t()]}} | {:error, term()}
  def read(repository, options \\ []) do
    [owner, name] = String.split(repository, "/")
    request = request(options)
    variables = %{owner: owner, name: name, after: nil}

    with {:error, {:graphql, messages}} = error <- pages(request, @query, variables, []) do
      if Enum.any?(messages, &(&1 =~ "read:project")),
        do: read_without_board(request, repository, variables),
        else: error
    end
  end

  # The board gives only the status, so the tickets must load without it.
  defp read_without_board(request, repository, variables) do
    with {:ok, %{issues: issues}} = result <- pages(request, @query_without_board, variables, []) do
      if issues != [] do
        Logger.warning(
          "#{repository}: the GitHub token has no read:project scope, so the board status is not known"
        )
      end

      result
    end
  end

  @doc "The closed issues of a repository."
  @spec closed(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  def closed(repository, options \\ []) do
    [owner, name] = String.split(repository, "/")
    closed_pages(request(options), %{owner: owner, name: name, after: nil}, [])
  end

  defp closed_pages(request, variables, all) do
    with {:ok, %{"issues" => page}} <- post(request, @closed_query, variables, "repository") do
      all =
        all ++
          for node <- page["nodes"] do
            node |> Map.take(~w(number title url)) |> Map.put("closed_at", node["closedAt"])
          end

      if page["pageInfo"]["hasNextPage"],
        do: closed_pages(request, %{variables | after: page["pageInfo"]["endCursor"]}, all),
        else: {:ok, all}
    end
  end

  @doc "All open pull requests, and the merged ones with a change after `since`."
  @spec pulls(String.t(), DateTime.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  def pulls(repository, since, options \\ []) do
    [owner, name] = String.split(repository, "/")
    request = request(options)
    variables = %{owner: owner, name: name, after: nil}

    with {:ok, open} <-
           pull_pages(request, Map.merge(variables, %{states: ["OPEN"], open: true}), nil, []),
         {:ok, merged} <-
           pull_pages(
             request,
             Map.merge(variables, %{states: ["MERGED"], open: false}),
             since,
             []
           ),
         do: {:ok, open ++ merged}
  end

  defp pull_pages(request, variables, since, all) do
    with {:ok, %{"pullRequests" => page}} <- post(request, @pulls_query, variables, "repository") do
      new =
        Enum.take_while(page["nodes"], &(!since or DateTime.after?(time(&1["updatedAt"]), since)))

      all = all ++ Enum.map(new, &pull/1)

      if page["pageInfo"]["hasNextPage"] and length(new) == length(page["nodes"]),
        do: pull_pages(request, %{variables | after: page["pageInfo"]["endCursor"]}, since, all),
        else: {:ok, all}
    end
  end

  defp pull(node) do
    commit = List.first(node["commits"]["nodes"] || [])

    %{
      "number" => node["number"],
      "title" => node["title"],
      "url" => node["url"],
      "draft" => node["isDraft"],
      "branch" => node["headRefName"],
      "base" => node["baseRefName"],
      "head" => node["headRefOid"],
      "fork" => node["isCrossRepository"],
      "merge_commit" => node["mergeCommit"]["oid"],
      "updated_at" => node["updatedAt"],
      "merged_at" => node["mergedAt"],
      "conflict" => node["mergeable"] == "CONFLICTING",
      "review" => node["reviewDecision"],
      "checks" => commit["commit"]["statusCheckRollup"]["state"],
      "closes" =>
        for(
          issue <- node["closingIssuesReferences"]["nodes"],
          do: "#{issue["repository"]["nameWithOwner"]}##{issue["number"]}"
        )
    }
  end

  @doc "The counts of all repositories of an owner. The commits cover 30 days."
  @spec repositories(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  def repositories(owner, options \\ []) do
    since = DateTime.utc_now(:second) |> DateTime.add(-30, :day) |> DateTime.to_iso8601()
    repository_pages(request(options), %{owner: owner, after: nil, since: since}, [])
  end

  defp repository_pages(request, variables, all) do
    with {:ok, %{"repositories" => page}} <-
           post(request, @repositories_query, variables, "repositoryOwner") do
      all = all ++ Enum.map(page["nodes"], &counts/1)

      if page["pageInfo"]["hasNextPage"],
        do: repository_pages(request, %{variables | after: page["pageInfo"]["endCursor"]}, all),
        else: {:ok, all}
    end
  end

  defp counts(node) do
    %{
      "repository" => node["nameWithOwner"],
      "url" => node["url"],
      "archived" => node["isArchived"],
      "pushed_at" => node["pushedAt"],
      "issues" => node["issues"]["totalCount"],
      "pulls" => node["pullRequests"]["totalCount"],
      "commits" => node["defaultBranchRef"]["target"]["history"]["totalCount"] || 0
    }
  end

  defp request(options) do
    {token, options} = Keyword.pop_lazy(options, :token, &Koba.GitHub.Token.read/0)

    Req.new(
      [
        url: "https://api.github.com/graphql",
        auth: {:bearer, token},
        user_agent: "koba",
        receive_timeout: 20_000,
        # Each request is a read, so a second try is safe although it is a POST.
        retry: :transient
      ] ++ options
    )
  end

  defp pages(request, query, variables, issues) do
    with {:ok, repository} <- post(request, query, variables, "repository") do
      page = repository["issues"]
      issues = issues ++ Enum.map(page["nodes"], &issue/1)

      if page["pageInfo"]["hasNextPage"],
        do: pages(request, query, %{variables | after: page["pageInfo"]["endCursor"]}, issues),
        else: {:ok, %{issues: issues, tags: Enum.map(repository["refs"]["nodes"], & &1["name"])}}
    end
  end

  defp post(request, query, variables, field) do
    case Req.post(request, json: %{query: query, variables: variables}) do
      {:ok, %{status: 200, body: %{"errors" => errors}}} ->
        {:error, {:graphql, Enum.map(errors, & &1["message"])}}

      {:ok, %{status: 200, body: %{"data" => %{^field => %{} = found}}}} ->
        {:ok, found}

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, error} ->
        {:error, {:request, Exception.message(error)}}
    end
  end

  defp issue(node) do
    {board_status, board_status_at} = board_status(node["projectItems"])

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

  defp board_status(%{
         "nodes" => [%{"fieldValueByName" => %{"name" => name, "updatedAt" => at}} | _]
       }),
       do: {name, time(at)}

  defp board_status(_), do: {nil, nil}

  defp time(text) do
    {:ok, time, 0} = DateTime.from_iso8601(text)
    time
  end
end
