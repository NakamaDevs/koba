defmodule Koba.Tickets.Rules do
  @moduledoc """
  Infers the state of an issue from its text and the release tags.

  The rules read the newest comment. They read the issue body only when there
  is no comment, because an old body can contradict later work. When no rule
  matches, the state is `:unknown`. The rules never guess.
  """

  alias Koba.Tickets.{Finding, Issue}

  # The name in the text, and the tag prefix of that component.
  @components [
    {"chrome extension", "chrome-extension"},
    {"desktop", "desktop"},
    {"mobile", "mobile"},
    {"server", "server"},
    {"admin", "admin"},
    {"alfred", "alfred"},
    {"web", "web"},
    {"cli", "cli"},
    {"mcp", "mcp"}
  ]

  @owner ~r/\b(wait\w*|until|needs?|requires?|left|open)\b.*\bowner\b|\bowner('s)? (steps?|must|has to|confirms?)\b/i
  @not_built ~r/\bno code\b|\bnot on main\b|\bnot built\b/i
  @open ~r/^open:/i

  @spec infer(Issue.t(), keyword()) :: Finding.t()
  def infer(issue, opts)

  def infer(%Issue{board_status: "Todo"}, _opts), do: %Finding{state: :new, rule: "not_started"}

  def infer(%Issue{} = issue, opts) do
    tags = Keyword.fetch!(opts, :tags)
    source = source(issue)
    sentences = sentences(source.body)
    versions = Enum.flat_map(sentences, &versions/1)
    released? = Enum.any?(versions, &released?(&1, tags))

    missing_release(sentences, tags, source) ||
      not_built(sentences, source) ||
      owner(sentences, released?, source) ||
      open_check(sentences, released?, source) ||
      %Finding{state: :unknown, rule: "no_rule_matched"}
  end

  defp source(%Issue{comments: []} = issue),
    do: %{body: issue.body || "", url: issue.url, created_at: issue.created_at}

  defp source(%Issue{comments: comments}), do: Enum.max_by(comments, & &1.created_at, DateTime)

  defp missing_release(sentences, tags, source) do
    found =
      for sentence <- sentences,
          version <- versions(sentence),
          not released?(version, tags),
          do: {sentence, tag(version)}

    case found do
      [] ->
        nil

      [{sentence, _} | _] ->
        missing = found |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
        fields = [waiting_for: :release, missing_releases: missing]
        finding(:releasing, "release_without_tag", sentence, source, fields)
    end
  end

  defp not_built(sentences, source) do
    if sentence = Enum.find(sentences, &(&1 =~ @not_built)),
      do: finding(:building, "part_not_on_main", sentence, source, [])
  end

  defp owner(sentences, released?, source) do
    if sentence = Enum.find(sentences, &(&1 =~ @owner)) do
      state = if released?, do: :accepting, else: :waiting_answer
      finding(state, "owner_action", sentence, source, waiting_for: :person)
    end
  end

  defp open_check(sentences, true, source) do
    if sentence = Enum.find(sentences, &(&1 =~ @open)),
      do: finding(:accepting, "open_check", sentence, source, waiting_for: :check)
  end

  defp open_check(_sentences, false, _source), do: nil

  defp finding(state, rule, sentence, source, fields) do
    struct!(
      %Finding{
        state: state,
        rule: rule,
        quote: sentence,
        source_url: source.url,
        since: source.created_at
      },
      fields
    )
  end

  # A newer tag of the component also releases an older version.
  defp released?({prefix, version}, tags) do
    Enum.any?(tags, fn tag ->
      with ^prefix <> "-v" <> tagged <- tag,
           {:ok, tagged} <- Version.parse(tagged) do
        Version.compare(tagged, version) != :lt
      else
        _ -> false
      end
    end)
  end

  defp tag({prefix, version}), do: "#{prefix}-v#{version}"

  defp versions(sentence) do
    for {name, prefix} <- @components,
        [_, version] <- Regex.scan(~r/\b#{name} (?:app )?v?(\d+\.\d+\.\d+)\b/i, sentence),
        do: {prefix, version}
  end

  defp sentences(markdown) do
    markdown
    |> String.replace(~r/\[([^\]]*)\]\([^)]*\)/, "\\1")
    |> String.replace(["**", "`"], "")
    |> String.split(~r/(?<=[.!?])\s+|\n+/, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end
end
