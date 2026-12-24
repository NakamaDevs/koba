defmodule Koba.Tickets.Store do
  @moduledoc "Saves and reads findings through the ticket agents."

  alias Jido.AgentServer
  alias Koba.Tickets.{Finding, TicketAgent}

  @spec observe(String.t(), pos_integer(), Finding.t()) :: :ok | {:error, term()}
  def observe(repository, number, %Finding{} = finding) do
    with {:ok, address} <- Jido.agent_address(Koba.Jido, id(repository, number)),
         :ok <- ensure_created(address),
         {:ok, server} <- Jido.activate_agent(Koba.Jido, address),
         :ok <- AgentServer.await_ready(server),
         {:ok, signal} <- TicketAgent.observed_signal(%{finding: dump(finding)}),
         {:ok, %{status: :committed}} <- AgentServer.call(server, signal) do
      :ok
    else
      {:ok, turn} -> {:error, {:not_committed, turn}}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec fetch(String.t(), pos_integer()) :: {:ok, Finding.t()} | {:error, term()}
  def fetch(repository, number) do
    case Jido.Persistence.load_agent_with_revision(
           Koba.Jido,
           TicketAgent,
           id(repository, number)
         ) do
      {:ok, %{state: %{finding: finding}}, _revision} when finding != %{} -> {:ok, load(finding)}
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

  defp dump(finding) do
    %{
      "state" => Atom.to_string(finding.state),
      "rule" => finding.rule,
      "quote" => finding.quote,
      "source_url" => finding.source_url,
      "since" => finding.since && DateTime.to_iso8601(finding.since),
      "waiting_for" => finding.waiting_for && Atom.to_string(finding.waiting_for),
      "missing_releases" => finding.missing_releases
    }
  end

  defp load(map) do
    %Finding{
      state: String.to_existing_atom(map["state"]),
      rule: map["rule"],
      quote: map["quote"],
      source_url: map["source_url"],
      since: parse_time(map["since"]),
      waiting_for: map["waiting_for"] && String.to_existing_atom(map["waiting_for"]),
      missing_releases: map["missing_releases"]
    }
  end

  defp parse_time(nil), do: nil

  defp parse_time(text) do
    {:ok, time, 0} = DateTime.from_iso8601(text)
    time
  end
end
