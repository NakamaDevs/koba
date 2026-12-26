defmodule Koba.Work.Question do
  @moduledoc """
  One question of an agent for the owner. See `docs/specs/k21-questions.md`.

  `check/1` does the same check as `priv/work/event.pl`, which can be on another computer. The
  examples in `test/support/questions.json` go through both.
  """
  use Ecto.Schema

  schema "work_questions" do
    belongs_to :run, Koba.Work.Run, type: :binary_id
    # The next three are only for a question of a step (K23).
    belongs_to :attempt, Koba.Work.Attempt, type: :binary_id
    field :reason, :string
    field :needed_step, :integer
    field :repository, :string
    field :number, :string
    field :step, :integer
    field :line, :integer
    field :position, :integer
    field :parts, :map
    # "open", "answered", or "closed"
    field :state, :string, default: "open"
    # With more than one question, an answer that Koba did not send yet.
    field :selected, :string
    # The name of an answer, or the words of the owner.
    field :answer, :string
    # "answer", "terminal", "message", "stop", "agent", or "replaced"
    field :closed_by, :string
    field :asked_at, :utc_datetime
    field :closed_at, :utc_datetime
  end

  @doc "The names of the answers."
  def names(question), do: Enum.map(question.parts["answers"], & &1["name"])

  @doc "The answers, the recommended one first."
  def answers(question) do
    recommended = question.parts["recommended"]["answer"]
    Enum.sort_by(question.parts["answers"], &(&1["name"] != recommended))
  end

  @doc "Gives the parts of each question, or each wrong part."
  def check(%{} = data) do
    case list(data["questions"], "questions", 1, 4, &question/2) do
      [] -> {:ok, Enum.map(data["questions"], &parts/1)}
      errors -> {:error, errors}
    end
  end

  def check(_data), do: {:error, ["the file is not an object"]}

  defp question(%{} = question, at) do
    answers = question["answers"]

    [
      sentence(question["question"], "#{at}.question"),
      text(question["why_now"], "#{at}.why_now", 300),
      list(question["facts"], "#{at}.facts", 1, 5, &fact/2),
      list(answers, "#{at}.answers", 2, 4, &answer/2),
      names(answers, at),
      recommended(question["recommended"], "#{at}.recommended", answers),
      text(question["waits"], "#{at}.waits", 200),
      text(question["continues"], "#{at}.continues", 200)
    ]
    |> List.flatten()
  end

  defp question(_, at), do: ["#{at} is not an object"]

  defp sentence(value, at) do
    with [] <- text(value, at, 160),
         false <- String.ends_with?(value, "?"),
         do: ["#{at} does not end with ?"],
         else: (
           true -> []
           errors -> errors
         )
  end

  defp fact(%{} = fact, at) do
    source =
      case {fact["file"], fact["url"]} do
        {nil, nil} -> ["#{at}.file is missing"]
        {file, nil} -> file(file, "#{at}.file")
        {nil, url} -> url(url, "#{at}.url")
        _ -> ["#{at} has a file and a url"]
      end

    text(fact["text"], "#{at}.text", 200) ++ source
  end

  defp fact(_, at), do: ["#{at} is not an object"]

  defp file(value, at) do
    with [] <- text(value, at, 300) do
      if value =~ ~r{\A[/~]} or ".." in String.split(value, "/"),
        do: ["#{at} is not a path in the worktree"],
        else: []
    end
  end

  defp url(value, at) do
    with [] <- text(value, at, 500) do
      if value =~ ~r{\Ahttps://[A-Za-z0-9.-]+(?::[0-9]+)?(?:[/?\#][\x21-\x7e]*)?\z},
        do: [],
        else: ["#{at} is not an https address"]
    end
  end

  defp answer(%{} = answer, at) do
    undo =
      case answer["can_undo"] do
        nil -> ["#{at}.can_undo is missing"]
        value when is_boolean(value) -> []
        _ -> ["#{at}.can_undo is not true or false"]
      end

    text(answer["name"], "#{at}.name", 60) ++ text(answer["result"], "#{at}.result", 200) ++ undo
  end

  defp answer(_, at), do: ["#{at} is not an object"]

  defp names(answers, at) do
    names = known(answers)
    if names == Enum.uniq(names), do: [], else: ["#{at}.answers has a name two times"]
  end

  defp known(answers) when is_list(answers),
    do: for(%{"name" => "" <> name} <- answers, do: name)

  defp known(_), do: []

  defp recommended(nil, at, _answers), do: ["#{at} is missing"]

  defp recommended(%{} = recommended, at, answers) do
    name =
      with [] <- text(recommended["answer"], "#{at}.answer", 60) do
        if recommended["answer"] in known(answers),
          do: [],
          else: ["#{at}.answer is not the name of an answer"]
      end

    name ++ text(recommended["reason"], "#{at}.reason", 300)
  end

  defp recommended(_, at, _answers), do: ["#{at} is not an object"]

  defp list(nil, at, _min, _max, _check), do: ["#{at} is missing"]

  defp list(values, at, min, max, check) when is_list(values) do
    if length(values) in min..max do
      values
      |> Enum.with_index()
      |> Enum.flat_map(fn {value, index} -> check.(value, "#{at}[#{index}]") end)
    else
      ["#{at} has #{length(values)} parts, and must have #{min} to #{max}"]
    end
  end

  defp list(_, at, _min, _max, _check), do: ["#{at} is not a list"]

  # The characters and not the letters, as Perl counts them.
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

  # Only what the page knows.
  defp parts(question) do
    question
    |> Map.take(~w(question why_now waits continues))
    |> Map.merge(%{
      "facts" => Enum.map(question["facts"], &source/1),
      "answers" => Enum.map(question["answers"], &Map.take(&1, ~w(name result can_undo))),
      "recommended" => Map.take(question["recommended"], ~w(answer reason))
    })
  end

  defp source(fact) do
    if is_binary(fact["commit"]) and fact["commit"] =~ ~r/\A[0-9a-f]{40,64}\z/,
      do: Map.take(fact, ~w(text file url commit)),
      else: Map.take(fact, ~w(text file url))
  end
end
