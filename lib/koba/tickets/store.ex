defmodule Koba.Tickets.Store do
  @moduledoc "Saves and reads findings through the ticket agents."

  alias Jido.AgentServer
  alias Koba.Tickets.{Finding, Issue, Ticket, TicketAgent}

  @spec observe(String.t(), Issue.t(), Finding.t()) :: :ok | {:error, term()}
  def observe(repository, %Issue{} = issue, %Finding{} = finding),
    do: save(repository, issue.number, dump(issue, finding))

  @doc "Saves the map from `dump/2`."
  def save(repository, number, ticket) do
    with {:ok, address} <- Jido.agent_address(Koba.Jido, id(repository, number)),
         :ok <- ensure_created(address),
         {:ok, server} <- Jido.activate_agent(Koba.Jido, address),
         :ok <- AgentServer.await_ready(server),
         {:ok, signal} <- TicketAgent.observed_signal(%{ticket: ticket}),
         {:ok, %{status: :committed}} <- AgentServer.call(server, signal) do
      :ok
    else
      {:ok, turn} -> {:error, {:not_committed, turn}}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec fetch(String.t(), pos_integer() | String.t()) :: {:ok, Ticket.t()} | {:error, term()}
  def fetch(repository, number) do
    case Jido.Persistence.load_agent_with_revision(
           Koba.Jido,
           TicketAgent,
           id(repository, number)
         ) do
      {:ok, %{state: %{ticket: ticket}}, _revision} when ticket != %{} -> {:ok, load(ticket)}
      {:ok, _agent, _revision} -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp ensure_created(address) do
    case Jido.create_agent(Koba.Jido, address, TicketAgent) do
      {:ok, _address} -> :ok
      {:error, :conflict} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp id(repository, number), do: "#{repository}##{number}"

  @doc "A ticket as a map with JSON values."
  def dump(issue, finding) do
    %{
      "number" => issue.number,
      "aliases" => issue.aliases,
      "links" => issue.links,
      "parts" => parts(issue.body),
      "title" => issue.title,
      "url" => issue.url,
      "board_status" => issue.board_status,
      "state" => Atom.to_string(finding.state),
      "rule" => finding.rule,
      "quote" => finding.quote,
      "source_url" => finding.source_url,
      "since" => finding.since && DateTime.to_iso8601(finding.since),
      "waiting_for" => finding.waiting_for && Atom.to_string(finding.waiting_for),
      "missing_releases" => finding.missing_releases
    }
  end

  # The line "Parts: apps/web, apps/api" names the parts of the repository that a ticket changes.
  defp parts(body) do
    for [names] <- Regex.scan(~r/^Parts:(.*)$/m, body || "", capture: :all_but_first),
        name <- String.split(names, ","),
        name = name |> String.trim() |> String.trim_trailing("/"),
        name != "",
        uniq: true,
        do: name
  end

  def load(map) do
    %Ticket{
      number: map["number"],
      aliases: map["aliases"] || [],
      links: map["links"] || [],
      parts: map["parts"] || [],
      title: map["title"],
      url: map["url"],
      board_status: map["board_status"],
      finding: load_finding(map)
    }
  end

  defp load_finding(map) do
    %Finding{
      state: known(map["state"], Finding.states()),
      rule: map["rule"],
      quote: map["quote"],
      source_url: map["source_url"],
      since: parse_time(map["since"]),
      waiting_for: map["waiting_for"] && known(map["waiting_for"], Finding.waits()),
      missing_releases: map["missing_releases"]
    }
  end

  defp known(text, atoms),
    do: Enum.find(atoms, &(Atom.to_string(&1) == text)) || raise("unknown value #{text}")

  defp parse_time(nil), do: nil

  defp parse_time(text) do
    {:ok, time, 0} = DateTime.from_iso8601(text)
    time
  end
end
