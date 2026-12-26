defmodule Koba.Tasks.Publisher do
  @moduledoc """
  Sends one report to the Discord thread of its project through Oshaberi, and waits until it
  is delivered. See `docs/specs/k15-step-by-hand.md`.

  Only a person starts this, in the page of a task. No schedule calls it.
  """

  @longest 2_000
  @looks 60

  @doc "What is missing before Koba can publish, or nil."
  def problem(config) do
    cond do
      config["discord"] == nil ->
        "Add discord to koba.json first"

      token() == nil ->
        "Koba has no OSHABERI_API_TOKEN. Start Koba again, and approve the request of 1Password"

      true ->
        nil
    end
  end

  @doc "The thread of a project in `koba.json`, or nil."
  def thread(config, project), do: get_in(config, ["discord", "threads", project])

  def link(config, thread),
    do: "https://discord.com/channels/#{config["discord"]["guild"]}/#{thread}"

  def text(title, project, report),
    do: String.slice("**#{title}: #{project}**\n#{report}", 0, @longest)

  @doc "The key is the same for the same text, so that Oshaberi sends it one time."
  def key(run_id, project, text) do
    hash = :crypto.hash(:sha256, [project, 0, text]) |> Base.encode16(case: :lower)
    "koba-#{run_id}-#{binary_part(hash, 0, 24)}"
  end

  @doc """
  Gives `{:ok, link}` after the delivery. With `:dry?`, it does all that comes before the
  message, sends nothing, and gives `{:dry, text}`. Other options: `:token`, `:wait` in milliseconds between
  two looks, and options of `Req` in `:req`.
  """
  def publish(config, run_id, title, item, options \\ []) do
    thread = thread(config, item.name)
    text = text(title, item.name, item.report)
    request = request(config, options)

    with nil <- if(!options[:token], do: problem(config)),
         {:thread, true} <- {:thread, is_binary(thread)},
         {:ok, name} <- destination(request, thread),
         false <- options[:dry?] == true,
         {:ok, id} <- send_message(request, name, text, key(run_id, item.name, text)),
         :ok <- delivered(request, id, options[:wait] || 1_000, @looks) do
      {:ok, link(config, thread)}
    else
      true -> {:dry, text}
      {:thread, false} -> {:error, "This project has no thread in koba.json"}
      {:error, message} -> {:error, message}
      message when is_binary(message) -> {:error, message}
    end
  end

  defp request(config, options) do
    [
      base_url: get_in(config, ["discord", "url"]) || "",
      auth: {:bearer, options[:token] || token() || ""},
      # A second POST has the same key, but the owner must see an error at once.
      retry: false,
      redirect: false,
      receive_timeout: 15_000
    ]
    |> Req.new()
    |> Req.merge(options[:req] || [])
  end

  # The thread must be in the list of the service itself.
  defp destination(request, thread) do
    case Req.get(request, url: "/v1/destinations") do
      {:ok, %{status: 200, body: %{"destinations" => destinations}}} ->
        case Enum.find(destinations, &(&1["thread_id"] == thread and &1["available"] != false)) do
          nil -> {:error, "Oshaberi has no destination for the thread of this project"}
          %{"delivery_enabled" => false} -> {:error, "The delivery is off in Oshaberi"}
          %{"name" => name} -> {:ok, name}
        end

      other ->
        failed(other)
    end
  end

  defp send_message(request, destination, text, key) do
    body = %{destination: destination, content: text, idempotency_key: key}

    case Req.post(request, url: "/v1/messages", json: body) do
      {:ok, %{status: status, body: %{"id" => id}}} when status in [200, 202] -> {:ok, id}
      {:error, _} -> {:error, unsure()}
      other -> failed(other)
    end
  end

  defp delivered(_request, _id, _wait, 0), do: {:error, unsure()}

  defp delivered(request, id, wait, looks) do
    case Req.get(request, url: "/v1/messages/#{id}") do
      {:ok, %{status: 200, body: %{"status" => "delivered"}}} ->
        :ok

      {:ok, %{status: 200, body: %{"status" => "failed"} = body}} ->
        {:error, "Discord did not accept the message: #{body["error_code"] || "no reason"}"}

      # An uncertain message can still become a delivered one.
      _ ->
        Process.sleep(wait)
        delivered(request, id, wait, looks - 1)
    end
  end

  defp unsure, do: "It is not certain that the message arrived. Look at the thread first"

  defp failed({:ok, %{status: 401}}), do: {:error, "Oshaberi does not accept the token"}
  defp failed({:ok, %{status: status}}), do: {:error, "Oshaberi answered with status #{status}"}
  defp failed({:error, error}), do: {:error, "No answer: " <> Exception.message(error)}

  defp token do
    case System.get_env("OSHABERI_API_TOKEN") do
      "" -> nil
      # Only `scripts/server.sh` reads a reference.
      "op://" <> _ -> nil
      token -> token
    end
  end
end
