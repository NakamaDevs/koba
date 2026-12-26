defmodule Koba.Planner.Tracker do
  @moduledoc """
  Makes a ticket, and moves it from Backlog to Todo. This is the only module that writes to a
  tracker, and only a click of the owner calls it. A request that writes has no second try.
  """

  alias Koba.{Config, Linear, Workspace}

  @type status :: String.t()

  @doc ~s(Where a ticket of the repository can go: `{"linear:<project>", name}` or `{"github", name}`.)
  def targets(repository) do
    config = Workspace.config()

    linear =
      for project <- Config.linear_projects(config, repository),
          do: {"linear:" <> project["id"], "Linear: " <> project["name"]}

    if linear == [] or Config.find(config, repository)["github_issues"],
      do: linear ++ [{"github", "GitHub issues"}],
      else: linear
  end

  @doc """
  Gives `{:ok, ticket}`, `{:error, reason}` when the tracker has no ticket, or `{:unsure, reason}`
  when Koba does not know it. `status` is "backlog" or "todo".
  """
  def create("linear:" <> project, _repository, title, body, status) do
    query = """
    query($id: String!) { project(id: $id) { teams(first: 1) { nodes {
      id states(first: 50) { nodes { id type position } } } } } }
    """

    with {:ok, %{"project" => %{"teams" => %{"nodes" => [team | _]}}}} <-
           linear(query, %{id: project}),
         {:ok, state} <- state(team["states"]["nodes"], status),
         input = %{
           teamId: team["id"],
           projectId: project,
           stateId: state,
           title: title,
           description: body
         },
         mutation = """
         mutation($input: IssueCreateInput!) { issueCreate(input: $input) {
           issue { id identifier url } } }
         """,
         {:ok, %{"issueCreate" => %{"issue" => %{} = issue}}} <-
           write(linear(mutation, %{input: input})) do
      {:ok, %{tracker_id: issue["id"], number: issue["identifier"], url: issue["url"], note: nil}}
    else
      {:ok, _} -> {:error, "Linear does not know this project or its team"}
      error -> error
    end
  end

  def create("github", repository, title, body, status) do
    case write(github_rest("/repos/#{repository}/issues", %{title: title, body: body})) do
      {:ok, issue} ->
        note =
          case board(repository, issue["node_id"], status) do
            :ok ->
              nil

            {:error, reason} ->
              "The issue exists, but its status on the board is not set: #{reason}"
          end

        {:ok,
         %{
           tracker_id: issue["node_id"],
           number: to_string(issue["number"]),
           url: issue["html_url"],
           note: note
         }}

      error ->
        error
    end
  end

  def create(_target, _repository, _title, _body, _status),
    do: {:error, "Koba does not know this tracker"}

  @doc "Moves a ticket that Koba made to Todo."
  def todo(%{target: "linear:" <> _} = item, _repository) do
    query =
      "query($id: String!) { issue(id: $id) { team { states(first: 50) { nodes { id type position } } } } }"

    mutation =
      "mutation($id: String!, $state: String!) { issueUpdate(id: $id, input: {stateId: $state}) { success } }"

    with {:ok, %{"issue" => %{"team" => %{"states" => %{"nodes" => states}}}}} <-
           linear(query, %{id: item.tracker_id}),
         {:ok, state} <- state(states, "todo"),
         {:ok, %{"issueUpdate" => %{"success" => true}}} <-
           linear(mutation, %{id: item.tracker_id, state: state}) do
      :ok
    else
      {:ok, _} -> {:error, "Linear did not move the issue"}
      {_, reason} -> {:error, reason}
    end
  end

  def todo(item, repository) do
    case board(repository, item.tracker_id, "todo") do
      :ok -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # The first state of the type. Linear has more than one type with a similar name.
  defp state(states, status) do
    type = if status == "todo", do: "unstarted", else: "backlog"

    states
    |> Enum.filter(&(&1["type"] == type))
    |> Enum.sort_by(& &1["position"])
    |> case do
      [state | _] -> {:ok, state["id"]}
      [] -> {:error, "The team in Linear has no state of the type #{type}"}
    end
  end

  # The board that the repository names. A repository without a board has no status.
  defp board(repository, issue, status) do
    [owner, name] = String.split(repository, "/")

    query = """
    query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) {
      projectsV2(first: 10, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes {
        id closed field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name } } }
      } } } }
    """

    add = """
    mutation($project: ID!, $issue: ID!) {
      addProjectV2ItemById(input: {projectId: $project, contentId: $issue}) { item { id } } }
    """

    with {:ok, %{"repository" => %{"projectsV2" => %{"nodes" => boards}}}} <-
           github(query, %{owner: owner, name: name}),
         %{} = board <- Enum.find(boards, &(!&1["closed"])) || :none,
         {:ok, %{"addProjectV2ItemById" => %{"item" => %{"id" => item}}}} <-
           github(add, %{project: board["id"], issue: issue}) do
      set(board, item, status)
    else
      :none -> :ok
      {:ok, _} -> {:error, "GitHub gave an answer that Koba does not know"}
      {_, reason} -> {:error, reason}
    end
  end

  defp set(board, item, status) do
    names = if status == "todo", do: ["todo", "to do", "ready"], else: ["backlog"]
    options = (board["field"] || %{})["options"] || []
    option = Enum.find(options, &(String.downcase(&1["name"]) in names))

    mutation = """
    mutation($project: ID!, $item: ID!, $field: ID!, $option: String!) {
      updateProjectV2ItemFieldValue(input: {projectId: $project, itemId: $item, fieldId: $field,
        value: {singleSelectOptionId: $option}}) { projectV2Item { id } } }
    """

    cond do
      option ->
        variables = %{
          project: board["id"],
          item: item,
          field: board["field"]["id"],
          option: option["id"]
        }

        case github(mutation, variables) do
          {:ok, _} -> :ok
          {_, reason} -> {:error, reason}
        end

      status == "todo" ->
        {:error, "the board has no Todo status"}

      true ->
        :ok
    end
  end

  # After a lost answer, the ticket can exist.
  defp write({:lost, reason}),
    do:
      {:unsure,
       "The answer did not arrive (#{reason}). Look in the tracker before you try again."}

  defp write(result), do: result

  defp linear(query, variables) do
    case Linear.Client.key(Workspace.config()["linear"]["workspace"]) do
      nil ->
        {:error, "Koba has no key for Linear"}

      key ->
        post("https://api.linear.app/graphql", [headers: [authorization: key]], %{
          query: query,
          variables: variables
        })
        |> data()
    end
  end

  defp github(query, variables) do
    post("https://api.github.com/graphql", github_auth(), %{query: query, variables: variables})
    |> data()
  end

  defp github_rest(path, body), do: post("https://api.github.com" <> path, github_auth(), body)

  defp github_auth, do: [auth: {:bearer, Koba.GitHub.Token.read()}]

  defp data({:ok, %{"errors" => [%{"message" => message} | _]}}), do: {:error, message}
  defp data({:ok, %{"data" => data}}), do: {:ok, data}
  defp data({:ok, _}), do: {:error, "The tracker gave an answer that Koba does not know"}
  defp data(error), do: error

  defp post(url, auth, body) do
    options = Application.get_env(:koba, :tracker_options, [])

    [url: url, user_agent: "koba", receive_timeout: 30_000, retry: false]
    |> Keyword.merge(auth)
    |> Keyword.merge(options)
    |> Req.new()
    |> Req.post(json: body)
    |> case do
      {:ok, %{status: status, body: body}} when status in 200..299 -> {:ok, body}
      {:ok, %{status: status, body: body}} when status < 500 -> {:error, refusal(status, body)}
      {:ok, %{status: status}} -> {:lost, "HTTP #{status}"}
      {:error, error} -> {:lost, Exception.message(error)}
    end
  end

  defp refusal(_status, %{"errors" => [%{"message" => message} | _]}), do: message
  defp refusal(status, %{"message" => message}), do: "#{message} (HTTP #{status})"
  defp refusal(status, _body), do: "HTTP #{status}"
end
