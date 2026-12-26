defmodule Koba.Work.Schema do
  @moduledoc """
  The JSON schema of the result of a step, for the structured output of Claude Code. It is the only
  description of a handoff for the agent. See `docs/specs/k23-steps-to-the-end.md`.

  A schema cannot say all rules, so `Koba.Work.Handoff` and `priv/work/event.pl` check the result too.
  """

  alias Koba.Work.Handoff

  @base ~w(result summary decisions files evidence questions)
  # What only one step gives.
  @only %{3 => ~w(criteria), 10 => ~w(findings data)}
  # What the later steps cannot work without.
  @needed %{
    3 => ~w(criteria files),
    5 => ~w(files),
    7 => ~w(files evidence),
    10 => ~w(findings data),
    11 => ~w(files evidence),
    16 => ~w(files)
  }

  @changed "Each file that you changed, as a path in the worktree."
  @outside "For each changed file that is not in the plan, write a decision with the path in its evidence."
  @files %{
    3 => @changed,
    5 =>
      "Each file that the later steps will make, change, or remove, also the tests, the documents, " <>
        "and the changelog, as a path in the worktree. A file that is not here stops the push.",
    7 => "#{@changed} #{@outside}",
    11 => "#{@changed} #{@outside}",
    16 =>
      "Each file with the version or the changelog that you changed. The program of the release " <>
        "then takes the newest version of the changelog."
  }
  @fix "#{@changed} For each one that is not in the list of the message, write a decision with the " <>
         "path in its evidence."

  @doc "The schema of a step. `kind` is `fix` for the correction of a program."
  def of(step, kind \\ "claude") do
    names = @base ++ Map.get(@only, step, [])
    needed = if kind == "fix", do: ~w(files), else: Map.get(@needed, step, [])
    object(~w(result summary) ++ needed, Map.new(names, &{&1, part(&1, step, kind)}))
  end

  defp part("result", 10, _),
    do: %{
      "enum" => ~w(done changes_needed nothing_to_do failed),
      "description" => "With an open finding, this is changes_needed."
    }

  defp part("result", _, _), do: %{"enum" => ~w(done nothing_to_do failed)}

  defp part("summary", _, _),
    do: text(400, "What you did, in at most 400 bytes, in one line.")

  defp part("files", _, "fix"), do: files(@fix)
  defp part("files", step, _), do: files(@files[step] || @changed)

  defp part("decisions", _, _) do
    list(
      20,
      "Each decision that you made.",
      object(~w(text reason), %{
        "text" => text(300),
        "reason" => text(300),
        "options" => list(4, "The other options.", text(200)),
        "evidence" => list(5, "Files or facts that show it.", text(200))
      })
    )
  end

  defp part("evidence", _, _) do
    list(
      40,
      "What proves the work. Each one has exactly one of test, command, and text. For each " <>
        "criterion that you prove, give its id as criterion, and a test or a command.",
      object([], %{
        "criterion" => identifier(),
        "test" =>
          text(300, "The path of a test file that has the id of the criterion in its text."),
        "command" => text(300, "A `mise run` task. Koba runs it again."),
        "text" => text(300, "Only a note. It proves no criterion.")
      })
    )
  end

  defp part("criteria", _, _) do
    list(
      40,
      "What must be true at the end, so that a test can check it.",
      object(~w(id text), %{
        "id" => identifier(),
        "text" => text(300),
        "owner" => flag("True only when no program can test it.")
      })
    )
  end

  defp part("findings", _, _) do
    list(
      20,
      "Each defect. Do not correct it, because the next step does this.",
      object(~w(text open), %{
        "text" => text(300),
        "file" => text(300, "A path in the worktree."),
        "open" => flag("True for each defect that is still there.")
      })
    )
  end

  defp part("data", _, _) do
    object(~w(destroys), %{
      "destroys" => flag("If the change destroys data."),
      "way_back" => text(300, "How to get the data back.")
    })
  end

  defp part("questions", _, _) do
    answer =
      object(~w(name result can_undo), %{
        "name" => text(60),
        "result" => text(200, "What happens then."),
        "can_undo" => flag()
      })

    fact =
      object(~w(text), %{
        "text" => text(200),
        "file" => text(300, "A path in the worktree. A fact has a file or a url."),
        "url" => text(500, "An https address.")
      })

    question = %{
      "reason" => %{"enum" => Handoff.reasons()},
      "needed_step" => %{
        "type" => "integer",
        "minimum" => 1,
        "maximum" => 20,
        "description" => "The first step that needs the answer."
      },
      "question" => text(160, "One sentence that ends with a question mark."),
      "why_now" => text(300),
      "facts" => 5 |> list("1 to 5 facts.", fact) |> Map.put("minItems", 1),
      "answers" => 4 |> list("2 to 4 answers.", answer) |> Map.put("minItems", 2),
      "recommended" =>
        object(~w(answer reason), %{
          "answer" => text(60, "The name of one of the answers."),
          "reason" => text(300)
        }),
      "waits" => text(200, "What waits for the answer."),
      "continues" => text(200, "What goes on without the answer.")
    }

    list(
      4,
      "Only for a decision that the rules of the message give to the owner. Leave it out otherwise.",
      object(Map.keys(question), question)
    )
  end

  defp object(needed, properties),
    do: %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => needed,
      "properties" => properties
    }

  defp list(max, about, items),
    do: %{"type" => "array", "maxItems" => max, "description" => about, "items" => items}

  defp files(about), do: list(100, about, text(300))
  defp text(max), do: %{"type" => "string", "maxLength" => max}
  defp text(max, about), do: Map.put(text(max), "description", about)
  defp identifier, do: text(40, "Letters, digits, `.`, `_`, and `-`, for example K1-AC1.")
  defp flag, do: %{"type" => "boolean"}
  defp flag(about), do: Map.put(flag(), "description", about)
end
