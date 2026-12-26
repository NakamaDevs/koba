defmodule Koba.Tickets.Rules do
  @moduledoc """
  Infers the state of an issue from its text and the release tags.

  A board status that names a wait gives the state. For `In Progress`, the
  text rules decide. They read the newest comment. They read the issue body only when there
  is no comment, because an old body can contradict later work. A body is mostly
  a requirement, so it seldom asks the owner. When no rule matches, the state is
  `:unknown`. The rules never guess. See `docs/specs/k1-observe.md`.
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

  @statuses %{
    "Needs spec" => {:clarifying, :agent},
    "In review" => {:verifying, :agent},
    "Push queue" => {:verifying, :agent},
    "Automated testing" => {:verifying, :agent},
    "Manual testing" => {:accepting, :person},
    "Awaiting release" => {:releasing, :release},
    "Awaiting deploy" => {:releasing, :deploy},
    "Deploy hold" => {:releasing, :deploy},
    "In QA" => {:accepting, :check},
    "Approval process" => {:blocked, :external},
    "Awaiting decision" => {:waiting_answer, :person},
    "Account setup" => {:waiting_answer, :person},
    "Budget approval" => {:waiting_answer, :person},
    "Credential lock" => {:waiting_answer, :person},
    "Permission block" => {:waiting_answer, :person},
    "Waiting on issue" => {:blocked, :issue},
    "Testing block" => {:blocked, :agent},
    "Machine block" => {:blocked, :external},
    "Runner block" => {:blocked, :external},
    "Quarantine" => {:blocked, :external},
    "Blocked" => {:blocked, :external},
    "Stale" => {:stale, :agent}
  }

  # For example: **Blocked, 2026-12-23. Waits on: the owner, a check.**
  @wait_line ~r/\A\W*[A-Z][\w ]*, \d{4}-\d\d-\d\d\. Waits on: (.+?)\.?\*\*/

  # What a comment says when the owner must do something.
  @owner Regex.compile!(
           Enum.join(
             [
               ~S"\b(wait\w*|until|needs?|requires?)\b.*\bowner\b",
               ~S"\b(stays?|remains?|is|still) open\b.*\bowner\b",
               ~S"\b(open|left):.*\bowner\b",
               ~S"\b(open (\w+ )?|left )for the owner\b",
               ~S"\bowner('s)? (steps?|must|has to|confirms?)\b"
             ],
             "|"
           ),
           "i"
         )
  # The text of an issue has requirements about the owner, so only this ticket itself can wait.
  @ticket_waits ~r/^((this|the) (ticket|issue) )?(waits|is waiting|is blocked|(stays|remains|is) open)\b.*\bowner\b/i
  @not_built ~r/\bno code\b|\bnot on main\b|\bnot built\b/i
  @open ~r/^open:/i

  @spec infer(Issue.t(), keyword()) :: Finding.t()
  def infer(issue, opts)

  def infer(%Issue{board_status: "Todo"}, _opts), do: %Finding{state: :new, rule: "not_started"}

  # An old comment with a wait does not count.
  def infer(%Issue{board_status: "Done"} = issue, _opts) do
    %Finding{
      state: :done,
      rule: "board_status",
      quote: "Board status: Done",
      source_url: issue.url,
      since: issue.board_status_at || issue.created_at
    }
  end

  def infer(%Issue{board_status: status} = issue, _opts) when is_map_key(@statuses, status) do
    {state, waiting_for} = @statuses[status]
    {quote, source_url} = wait_line(issue) || {"Board status: #{status}", issue.url}

    %Finding{
      state: state,
      rule: "board_status",
      quote: quote,
      source_url: source_url,
      since: issue.board_status_at || issue.created_at,
      waiting_for: if(quote =~ ~r/\bowner\b/i, do: :person, else: waiting_for)
    }
  end

  def infer(%Issue{board_status: "In Progress"} = issue, opts) do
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

  def infer(%Issue{}, _opts), do: %Finding{state: :unknown, rule: "unknown_board_status"}

  defp wait_line(%Issue{comments: comments}) do
    comments
    |> Enum.sort_by(& &1.created_at, {:desc, DateTime})
    |> Enum.find_value(fn comment ->
      case Regex.run(@wait_line, comment.body) do
        [_, waits_on] -> {waits_on, comment.url}
        nil -> nil
      end
    end)
  end

  defp source(%Issue{comments: []} = issue),
    do: %{body: issue.body || "", url: issue.url, created_at: issue.created_at, comment?: false}

  defp source(%Issue{comments: comments}),
    do: comments |> Enum.max_by(& &1.created_at, DateTime) |> Map.put(:comment?, true)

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
    # A text that names a release reports work, so it is not only a requirement.
    words = if source.comment? or released?, do: @owner, else: @ticket_waits

    if sentence = Enum.find(sentences, &(&1 =~ words)) do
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
    # A checklist item is a plan. It does not say what the ticket waits for now.
    |> String.replace(~r/^\s*[-*] \[[ x]\].*$/m, "")
    |> String.replace(~r/\[([^\]]*)\]\([^)]*\)/, "\\1")
    |> String.replace(["**", "`"], "")
    |> String.split(~r/(?<=[.!?])\s+|\n+/, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end
end
