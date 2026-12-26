defmodule Koba.Linear.Client do
  @moduledoc """
  Reads Linear with fixed GraphQL queries. This module has no function that writes.

  An issue has the same form as a GitHub issue. Its number is a text, `"APP-7"`.
  """

  alias Koba.Tickets.{Issue, Progress}

  @fields """
  identifier previousIdentifiers title url createdAt startedAt completedAt canceledAt description
  state { name type }
  project { id }
  labels(first: 20) { nodes { name } }
  attachments(first: 20) { nodes { url } }
  comments(last: 10) { nodes { body url createdAt } }
  """

  @open_query """
  query($filter: IssueFilter!, $after: String) {
    issues(first: 50, after: $after, filter: $filter) { pageInfo { hasNextPage endCursor } nodes { #{@fields} } }
  }
  """

  @closed_fields "identifier title url completedAt canceledAt state { type }"

  @numbers_query """
  query($team: String!, $numbers: [Float!], $after: String) {
    issues(first: 100, after: $after, filter: {team: {key: {eq: $team}}, number: {in: $numbers}}) {
      pageInfo { hasNextPage endCursor } nodes { #{@closed_fields} }
    }
  }
  """

  # Linear also finds an issue by a number that it had in another team.
  @issue_query "query($id: String!) { issue(id: $id) { #{@closed_fields} } }"

  @workspace_query """
  query($after: String) {
    organization { urlKey }
    teams(first: 100) { nodes { key } }
    projects(first: 100, after: $after) {
      pageInfo { hasNextPage endCursor } nodes {
        id name description status { type }
        issues(first: 1, filter: {state: {type: {nin: ["completed", "canceled", "duplicate"]}}}) { nodes { id } }
      }
    }
  }
  """

  @projects_query """
  query($after: String) {
    projects(first: 100, after: $after) {
      pageInfo { hasNextPage endCursor }
      nodes { id name description url status { name type } }
    }
  }
  """

  @states_query """
  query($id: String!) {
    project(id: $id) { teams(first: 20) { nodes { states(first: 100) { nodes { name type } } } } }
  }
  """

  @activity_query """
  query($filter: IssueFilter!, $after: String) {
    issues(first: 100, after: $after, filter: $filter) {
      pageInfo { hasNextPage endCursor }
      nodes { identifier title url updatedAt state { name type } project { id } }
    }
  }
  """

  @closed ~w(completed canceled duplicate)
  @open %{state: %{type: %{nin: @closed}}}

  # Work of now: the current cycle, or a ticket that somebody started.
  @active %{or: [%{cycle: %{isActive: %{eq: true}}}, %{state: %{type: %{eq: "started"}}}]}

  @doc "The key of a workspace. It stays in memory: Koba does not write it to a file or a log."
  def key(workspace) do
    own = workspace && System.get_env("LINEAR_API_KEY_" <> String.upcase(workspace))
    Enum.find([own, System.get_env("LINEAR_API_KEY")], &(&1 not in [nil, ""]))
  end

  @doc """
  The open issues of the projects, with the project and the linked pull requests of
  each. `linear` is that part of the file.
  """
  def open(projects, linear, options)
  def open([], _linear, _options), do: {:ok, []}

  def open(projects, linear, options) do
    filter = Map.put(@open, :project, %{id: %{in: projects}})
    filter = if linear["tickets"] == "active", do: Map.merge(filter, @active), else: filter
    read_open([filter], linear, options)
  end

  @doc "The open issues with these numbers, in any project."
  def numbered(numbers, linear, options) do
    numbers
    |> by_team()
    |> Enum.map(fn {team, numbers} ->
      Map.merge(@open, %{team: %{key: %{eq: team}}, number: %{in: numbers}})
    end)
    |> read_open(linear, options)
  end

  defp read_open(filters, linear, options) do
    statuses = linear["statuses"] || %{}
    read = &pages(@open_query, %{filter: &1}, "issues", options)

    with {:ok, nodes} <- collect(filters, read) do
      {:ok,
       for node <- nodes do
         %{
           issue: issue(node, statuses),
           # A repository can have its own meaning for this name.
           status: node["state"]["name"],
           project: node["project"] && node["project"]["id"],
           pulls: pulls(node)
         }
       end}
    end
  end

  @doc "The closed issues with these numbers, for example `[\"APP-7\"]`."
  def closed(numbers, options) do
    read = fn {team, numbers} ->
      pages(@numbers_query, %{team: team, numbers: numbers}, "issues", options)
    end

    with {:ok, nodes} <- numbers |> by_team() |> collect(read),
         missing = numbers -- Enum.map(nodes, & &1["identifier"]),
         {:ok, moved} <- collect(missing, &moved(&1, options)) do
      {:ok,
       for node <- nodes ++ moved, node["state"]["type"] in @closed do
         %{
           "number" => node["identifier"],
           "title" => node["title"],
           "url" => node["url"],
           "closed_at" => node["completedAt"] || node["canceledAt"]
         }
       end
       |> Enum.filter(& &1["closed_at"])}
    end
  end

  @doc "The name of the workspace, its team keys, and its projects that are not finished or have open issues."
  def workspace(options) do
    with {:ok, data} <- post(@workspace_query, %{after: nil}, options),
         {:ok, projects} <- pages(@workspace_query, %{}, "projects", options) do
      {:ok,
       %{
         workspace: data["organization"]["urlKey"],
         teams: data["teams"]["nodes"] |> Enum.map(& &1["key"]) |> Enum.sort(),
         projects:
           Enum.reject(
             projects,
             &(&1["status"]["type"] in @closed and &1["issues"]["nodes"] == [])
           )
       }}
    end
  end

  @doc "The states of the teams of these projects, without the closed ones."
  def states(projects, options) do
    read = fn id ->
      with {:ok, %{"project" => project}} <- post(@states_query, %{id: id}, options),
           do: {:ok, Enum.flat_map(project["teams"]["nodes"], & &1["states"]["nodes"])}
    end

    with {:ok, states} <- collect(projects, read),
         do: {:ok, states |> Enum.reject(&(&1["type"] in @closed)) |> Enum.uniq_by(& &1["name"])}
  end

  @doc "The queries of a review, for the page."
  def review_queries,
    do: "POST https://api.linear.app/graphql\n\n#{@projects_query}\n#{@activity_query}"

  @doc "All projects, each with its status."
  def projects(options), do: pages(@projects_query, %{}, "projects", options)

  @doc "The issues of projects that changed since a time, or that somebody works on."
  def activity(since, options) do
    changed = %{updatedAt: %{gt: DateTime.to_iso8601(since)}}
    filter = %{project: %{null: false}, or: [changed, %{state: %{type: %{eq: "started"}}}]}
    pages(@activity_query, %{filter: filter}, "issues", options)
  end

  # At most a hundred numbers in one request.
  defp by_team(numbers) do
    numbers
    |> Enum.group_by(&(&1 |> String.split("-") |> hd()), fn text ->
      text |> String.split("-") |> List.last() |> String.to_integer()
    end)
    |> Enum.flat_map(fn {team, numbers} ->
      for part <- Enum.chunk_every(numbers, 100), do: {team, part}
    end)
  end

  defp moved(number, options) do
    case post(@issue_query, %{id: number}, options) do
      {:ok, %{"issue" => node}} -> {:ok, [%{node | "identifier" => number}]}
      {:error, {:graphql, ["Entity not found" <> _]}} -> {:ok, []}
      error -> error
    end
  end

  defp collect(items, read) do
    Enum.reduce_while(items, {:ok, []}, fn item, {:ok, all} ->
      case read.(item) do
        {:ok, found} -> {:cont, {:ok, all ++ found}}
        error -> {:halt, error}
      end
    end)
  end

  defp pages(query, variables, field, options, after_cursor \\ nil, all \\ []) do
    with {:ok, data} <- post(query, Map.put(variables, :after, after_cursor), options) do
      page = data[field]
      all = [page["nodes"] | all]

      if page["pageInfo"]["hasNextPage"],
        do: pages(query, variables, field, options, page["pageInfo"]["endCursor"], all),
        else: {:ok, all |> Enum.reverse() |> Enum.concat()}
    end
  end

  defp post(query, variables, options) do
    {key, options} = Keyword.pop!(options, :key)

    request =
      Req.new(
        [
          url: "https://api.linear.app/graphql",
          headers: [authorization: key || ""],
          user_agent: "koba",
          receive_timeout: 30_000,
          # Each request is a read, so a second try is safe although it is a POST.
          retry: :transient
        ] ++ options
      )

    case key && Req.post(request, json: %{query: query, variables: variables}) do
      nil ->
        {:error, :no_linear_key}

      {:ok, %{body: %{"errors" => errors}}} ->
        {:error, {:graphql, Enum.map(errors, & &1["message"])}}

      {:ok, %{status: 200, body: %{"data" => data}}} ->
        {:ok, data}

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, error} ->
        {:error, {:request, Exception.message(error)}}
    end
  end

  defp issue(node, statuses) do
    created_at = time(node["createdAt"])

    %Issue{
      number: node["identifier"],
      aliases: node["previousIdentifiers"],
      links: pull_links(node),
      title: node["title"],
      url: node["url"],
      created_at: created_at,
      body: node["description"] || "",
      labels: Enum.map(node["labels"]["nodes"], & &1["name"]),
      board_status: meaning(node["state"], statuses),
      board_status_at: time(node["startedAt"]) || created_at,
      comments:
        for comment <- node["comments"]["nodes"] do
          %{body: comment["body"], url: comment["url"], created_at: time(comment["createdAt"])}
        end
    }
  end

  @doc "The status of Koba for a state of Linear: from the file, the same name, or the type."
  def meaning(%{"name" => name, "type" => type}, statuses) do
    same_name = &(String.downcase(&1) == String.downcase(name))

    statuses[name] || Enum.find(Progress.statuses(), same_name) ||
      if(type == "started", do: "In Progress", else: "Todo")
  end

  defp pulls(node) do
    for url <- pull_links(node), uniq: true do
      [_, _, _, owner, name | _] = String.split(url, "/")
      String.downcase("#{owner}/#{name}")
    end
  end

  # An attachment can go to one comment or file of the pull request.
  defp pull_links(node) do
    for %{"url" => url} <- node["attachments"]["nodes"],
        [link] <- [Regex.run(~r{\Ahttps://github\.com/[\w.-]+/[\w.-]+/pull/\d+}, url)],
        uniq: true,
        do: link
  end

  defp time(nil), do: nil

  defp time(text) do
    {:ok, time, 0} = DateTime.from_iso8601(text)
    DateTime.truncate(time, :second)
  end
end
