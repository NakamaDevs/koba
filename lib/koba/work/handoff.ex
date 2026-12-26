defmodule Koba.Work.Handoff do
  @moduledoc """
  What a step gives to the later steps. See `docs/specs/k23-steps-to-the-end.md`.

  `check/2` does the same check as `priv/work/event.pl`, which can be on another computer. The
  examples in `test/support/handoffs.json` go through both.
  """

  alias Koba.Work.Question

  @limit 6_000
  @results ~w(done nothing_to_do changes_needed failed)
  @reasons ~w(release_without_evidence destroys_data cost_or_public product_choice)
  @lists ~w(decisions files evidence criteria findings questions)

  # What each step gets, by the number of the step that made it. `:all` leaves out the reasons and
  # the other options of the decisions.
  @needs %{
    1 => [],
    2 => [{1, :all}],
    3 => [{1, ~w(summary)}, {2, :all}],
    4 => [],
    5 => [{2, ~w(files evidence)}, {3, :all}, {4, ~w(decisions)}],
    6 => [],
    7 => [
      {2, ~w(evidence)},
      {3, ~w(criteria decisions files)},
      {4, ~w(decisions)},
      {5, :all},
      {6, ~w(summary)}
    ],
    8 => [{3, ~w(files)}, {5, ~w(files)}, {7, ~w(files summary)}, {11, ~w(files summary)}],
    9 => [{8, ~w(commit)}],
    10 => [
      {3, ~w(criteria decisions files)},
      {4, ~w(decisions)},
      {5, ~w(files)},
      {7, ~w(evidence)},
      {8, ~w(commit)},
      {9, ~w(evidence)},
      {10, ~w(findings)},
      {11, ~w(evidence)}
    ],
    11 => [
      {3, ~w(criteria)},
      {4, ~w(decisions)},
      {5, ~w(files)},
      {9, ~w(evidence)},
      {10, ~w(findings)}
    ],
    12 => [
      {3, ~w(criteria)},
      {5, ~w(files)},
      {7, ~w(evidence decisions)},
      {8, ~w(commit)},
      {9, ~w(evidence decisions)},
      {10, ~w(findings data)},
      {11, ~w(evidence decisions)}
    ],
    13 => [{12, ~w(commit pull_request)}],
    14 => [{13, ~w(commit)}],
    15 => [{3, ~w(criteria)}, {7, ~w(summary)}, {14, ~w(summary)}],
    16 => [
      {3, ~w(criteria)},
      {5, ~w(files)},
      {7, ~w(summary evidence decisions)},
      {8, ~w(commit)},
      {9, ~w(evidence decisions)},
      {10, ~w(findings data)},
      {11, ~w(evidence decisions)},
      {14, ~w(evidence)},
      {15, ~w(result)}
    ],
    17 => [{14, ~w(evidence)}, {16, ~w(commit version)}],
    18 => [{16, ~w(version)}, {17, ~w(summary)}],
    19 => [{3, ~w(criteria)}, {16, ~w(version)}, {17, ~w(evidence)}, {18, ~w(summary)}],
    20 => for(step <- 1..19, do: {step, ~w(summary questions)})
  }

  # These sources exist only after a return or a correction, so their absence is not news.
  @sometimes [{8, 11}, {10, 10}, {10, 11}, {12, 11}, {16, 11}]

  def limit, do: @limit
  def reasons, do: @reasons
  def needs, do: @needs

  @doc "Reads the text of a handoff."
  def parse(text, step) when byte_size(text) <= @limit do
    case Jason.decode(text) do
      {:ok, data} -> check(data, step)
      {:error, _} -> {:error, ["the file is not JSON"]}
    end
  end

  def parse(_text, _step), do: {:error, ["the file has more than 6,000 bytes"]}

  @doc "Gives only the parts that Koba knows, or each wrong part."
  def check(%{} = data, step) do
    data = Map.merge(Map.new(@lists, &{&1, []}), data)

    errors =
      result(data["result"], step) ++
        summary(data["summary"]) ++
        list(data["decisions"], "decisions", 20, &decision/2) ++
        list(data["files"], "files", 100, &file/2) ++
        list(data["evidence"], "evidence", 40, &evidence/2) ++
        list(data["criteria"], "criteria", 40, &criterion/2) ++
        list(data["findings"], "findings", 20, &finding/2) ++
        data(data["data"]) ++
        questions(data["questions"])

    if errors == [], do: {:ok, known(data)}, else: {:error, errors}
  end

  def check(_data, _step), do: {:error, ["the file is not an object"]}

  @doc """
  The parts that this step gets, in the order of the steps. `handoffs` has the handoff of the
  newest attempt that counts, by step. A source without a handoff is `:missing`.
  """
  def for_step(4, handoffs) do
    for {step, handoff} <- Enum.sort(handoffs), step < 4, handoff["questions"] not in [nil, []] do
      {step, Map.take(handoff, ~w(questions))}
    end
  end

  def for_step(step, handoffs) do
    for {source, parts} <- @needs[step],
        # A plain `handoff = nil` would be a filter, and the source would silently not be there.
        handoff <- [handoffs[source]],
        handoff != nil or {step, source} not in @sometimes do
      {source, if(handoff, do: take(handoff, parts), else: :missing)}
    end
  end

  defp take(handoff, :all), do: handoff |> Map.delete("questions") |> short()
  defp take(handoff, parts), do: handoff |> Map.take(parts) |> short()

  defp short(%{"decisions" => decisions} = handoff),
    do: %{handoff | "decisions" => Enum.map(decisions, &Map.take(&1, ~w(text evidence)))}

  defp short(handoff), do: handoff

  defp result(nil, _step), do: ["result is missing"]
  defp result("changes_needed", 10), do: []
  defp result("changes_needed", _step), do: ["result can be changes_needed only in step 10"]

  defp result(result, _step),
    do:
      if(result in @results, do: [], else: ["result is not one of #{Enum.join(@results, ", ")}"])

  defp summary(value) do
    with [] <- text(value, "summary", 400),
         true <- byte_size(value) > 400,
         do: ["summary has more than 400 bytes"],
         else: (
           false -> []
           errors -> errors
         )
  end

  defp decision(%{} = decision, at) do
    text(decision["text"], "#{at}.text", 300) ++
      text(decision["reason"], "#{at}.reason", 300) ++
      list(decision["options"] || [], "#{at}.options", 4, &text(&1, &2, 200)) ++
      list(decision["evidence"] || [], "#{at}.evidence", 5, &text(&1, &2, 200))
  end

  defp decision(_, at), do: ["#{at} is not an object"]

  defp file(value, at) do
    with [] <- text(value, at, 300) do
      if value =~ ~r{\A[/~]} or ".." in String.split(value, "/"),
        do: ["#{at} is not a path in the worktree"],
        else: []
    end
  end

  # A text alone is only the word of a model, and the check of the evidence does not count it.
  defp evidence(%{} = evidence, at) do
    proof =
      case Enum.filter(~w(test command text), &(evidence[&1] != nil)) do
        ["test"] -> file(evidence["test"], "#{at}.test")
        [kind] -> text(evidence[kind], "#{at}.#{kind}", 300)
        _ -> ["#{at} does not have exactly one of test, command, and text"]
      end

    if(evidence["criterion"] == nil,
      do: [],
      else: identifier(evidence["criterion"], "#{at}.criterion")
    ) ++ proof
  end

  defp evidence(_, at), do: ["#{at} is not an object"]

  defp criterion(%{} = criterion, at) do
    identifier(criterion["id"], "#{at}.id") ++
      text(criterion["text"], "#{at}.text", 300) ++
      flag(criterion["owner"] || false, "#{at}.owner")
  end

  defp criterion(_, at), do: ["#{at} is not an object"]

  defp finding(%{} = finding, at) do
    text(finding["text"], "#{at}.text", 300) ++
      if(finding["file"] == nil, do: [], else: file(finding["file"], "#{at}.file")) ++
      flag(finding["open"], "#{at}.open")
  end

  defp finding(_, at), do: ["#{at} is not an object"]

  defp data(nil), do: []

  defp data(%{} = data) do
    flag(data["destroys"], "data.destroys") ++
      if(data["way_back"] == nil, do: [], else: text(data["way_back"], "data.way_back", 300))
  end

  defp data(_), do: ["data is not an object"]

  defp questions([]), do: []

  defp questions(questions) do
    case Question.check(%{"questions" => questions}) do
      {:error, errors} ->
        errors

      {:ok, _} ->
        for {question, index} <- Enum.with_index(questions),
            error <- question(question, "questions[#{index}]"),
            do: error
    end
  end

  defp question(question, at) do
    reason =
      if question["reason"] in @reasons,
        do: [],
        else: ["#{at}.reason is not one of #{Enum.join(@reasons, ", ")}. Decide by yourself."]

    needed =
      if question["needed_step"] in 1..20,
        do: [],
        else: ["#{at}.needed_step is not a number from 1 to 20"]

    reason ++ needed
  end

  defp identifier(value, at) do
    with [] <- text(value, at, 40) do
      if value =~ ~r/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/, do: [], else: ["#{at} is not an identifier"]
    end
  end

  defp flag(value, _at) when is_boolean(value), do: []
  defp flag(nil, at), do: ["#{at} is missing"]
  defp flag(_, at), do: ["#{at} is not true or false"]

  defp list(values, at, max, check) when is_list(values) do
    if length(values) <= max do
      values
      |> Enum.with_index()
      |> Enum.flat_map(fn {value, index} -> check.(value, "#{at}[#{index}]") end)
    else
      ["#{at} has #{length(values)} parts, and must have 0 to #{max}"]
    end
  end

  defp list(_, at, _max, _check), do: ["#{at} is not a list"]

  # The same words as `Koba.Work.Question`.
  defp text(nil, at, _max), do: ["#{at} is missing"]

  defp text("" <> value, at, max) do
    size = length(String.codepoints(value))

    cond do
      value =~ ~r/\A *\z/ -> ["#{at} is missing"]
      value =~ ~r/[\x00-\x1f\x7f]/ -> ["#{at} has a line break or a control character"]
      size > max -> ["#{at} has #{size} characters, and #{max} is the limit"]
      true -> []
    end
  end

  defp text(_, at, _max), do: ["#{at} is not a text"]

  defp known(data) do
    questions =
      if data["questions"] == [] do
        []
      else
        {:ok, parts} = Question.check(%{"questions" => data["questions"]})

        Enum.zip_with(parts, data["questions"], fn parts, question ->
          Map.merge(parts, Map.take(question, ~w(reason needed_step)))
        end)
      end

    data
    |> Map.take(~w(result summary files data) ++ @lists)
    |> Map.merge(%{
      "decisions" => each(data["decisions"], ~w(text reason options evidence)),
      "evidence" => each(data["evidence"], ~w(criterion test command text)),
      "criteria" => each(data["criteria"], ~w(id text owner)),
      "findings" => each(data["findings"], ~w(text file open)),
      "questions" => questions
    })
  end

  defp each(values, keys), do: Enum.map(values, &Map.take(&1, keys))
end
