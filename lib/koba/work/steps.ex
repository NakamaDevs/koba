defmodule Koba.Work.Steps do
  @moduledoc """
  What an agent does in each step. The owner can change it for all repositories or for one.
  The names come from `Koba.Tickets.Progress`.
  """

  import Ecto.Query, only: [from: 2]

  alias Koba.Repo
  alias Koba.Tickets.Progress
  alias Koba.Work.Step

  # A file with only this line skips the step.
  @skip "Skip this step."

  @defaults %{
    1 => "Read the ticket and its comments. Look for a ticket that already covers it.",
    2 =>
      "Say what kind of work it is, which parts of the code it touches, and how large it is. Reproduce a defect first.",
    3 =>
      "Write what must be true at the end, as criteria that a test can check. Put the spec where this repository keeps its specs.",
    4 =>
      "List the decisions that only the owner can make, with your recommendation for each. Ask them all in one call of `ask`, and stop. Go on when there are none.",
    5 => "Write a short plan with small changes in order, and how you test each one.",
    6 =>
      "Confirm that you are in the worktree of the ticket, on its branch, with the newest base.",
    7 => "Write a test that fails, then the code that makes it pass. Keep the change small.",
    8 => "Commit in small steps, with the number of the ticket in the body of the message.",
    9 =>
      "Run all the checks of this repository, for example `mise run verify`. Correct each failure. Do not turn a check off.",
    10 =>
      "Read the full difference as a reviewer: defects, security, missing tests, and extra code.",
    11 => "Correct what the review found, and run the checks again.",
    12 =>
      "Integrate the work as this repository says: a pull request, or a push to the main branch. Ask the owner first when you have no permission.",
    13 => "Confirm on the server that the main branch has the change.",
    14 =>
      "Look at the automated tests on the main branch. Correct a failure that this change made.",
    15 =>
      "Write for the owner how to test the change by hand, in a few short steps, and stop. Wait for the result.",
    16 => "Prepare the changelog, the version, and the notes. Ask the owner before you release.",
    17 => "Say how this repository deploys. Ask the owner before you deploy.",
    18 => "Say what the store or the approver needs, and what the owner must do.",
    19 => "Check the change on the real system, and only read there. Write down what you saw.",
    20 =>
      "Write a short report: what changed, the evidence, and what is still open. Prepare the text to close the ticket."
  }

  # Who does a step when the repository names no program. See K23.
  @program [6, 9, 12, 13, 14, 17]
  @program_first [1, 8, 16, 19, 20]
  @owner [4, 15, 18]

  def default(number), do: Map.fetch!(@defaults, number)

  @doc """
  Who does a step: `:program`, `:program_first` when Claude helps where the program cannot do it,
  `:claude`, or `:owner` when it is necessary.
  """
  def kind(number) when number in @program, do: :program
  def kind(number) when number in @program_first, do: :program_first
  def kind(number) when number in @owner, do: :owner
  def kind(number) when number in 1..20, do: :claude

  @doc """
  The programs that the repository names for a step, in the order in which they run: the one of the
  root, and then the one of each part, in the folder of this part.
  """
  def programs(number, parts) do
    for %{name: name, steps: %{^number => %{program: "" <> program} = file}} <- parts,
        do: %{part: name, program: program, path: file.path, limit: file[:limit]}
  end

  @doc """
  Each step with its instructions. `from` says who wrote them: Koba, the owner for all
  repositories, or the owner for this one.

  `parts` are the parent and the children from `Koba.Instructions`, in this order. Their texts
  are in `files`, and they come after the instructions. `skip?` is true when no part has work in
  this step.
  """
  def list(repository \\ "", parts \\ []) do
    name = String.downcase(repository)
    saved = Repo.all(from(s in Step, where: s.repository in ^Enum.uniq(["", name])))
    saved = Map.new(saved, &{{&1.repository, &1.number}, &1})

    for {number, title} <- Progress.steps() do
      own = name != "" && saved[{name, number}]
      all = saved[{"", number}]

      {step, from} =
        cond do
          own -> {own, :repository}
          all -> {all, :all}
          true -> {%{instructions: default(number), skipped: false}, :koba}
        end

      files = files(parts, number)

      %{
        number: number,
        name: title,
        instructions: step.instructions,
        skipped: step.skipped,
        from: from,
        files: files,
        skip?: skip?(step.skipped, files)
      }
    end
  end

  def get(repository, number, parts \\ []),
    do: repository |> list(parts) |> Enum.find(&(&1.number == number))

  defp files(parts, number) do
    for %{name: name, steps: %{^number => file}} <- parts,
        do: %{
          part: name,
          path: file.path,
          text: file.text,
          program: file.program,
          skipped: file.text == @skip
        }
  end

  # The parent decides for the repository, and a child only for its part.
  defp skip?(skipped, files) do
    {parent, children} = Enum.split_with(files, &(&1.part == ""))
    skipped = Enum.reduce(parent, skipped, fn file, _ -> file.skipped end)
    skipped and Enum.all?(children, & &1.skipped)
  end

  def save(repository, number, instructions, skipped?) when number in 1..20 do
    case String.trim(instructions) do
      "" ->
        {:error, "Write what the agent must do, or use the text of Koba"}

      text when byte_size(text) > 4_000 ->
        {:error, "The instructions are too long"}

      text ->
        Repo.insert!(
          %Step{
            repository: String.downcase(repository),
            number: number,
            instructions: text,
            skipped: skipped?
          },
          on_conflict: {:replace, [:instructions, :skipped]},
          conflict_target: [:repository, :number]
        )

        :ok
    end
  end

  @doc "The words for `from`."
  def source(:koba), do: "text of Koba"
  def source(:all), do: "text of the owner, for all repositories"
  def source(:repository), do: "text of the owner, for this repository"

  @doc "Removes the text of the owner, so that the more general one applies."
  def reset(repository, number) do
    name = String.downcase(repository)
    Repo.delete_all(from(s in Step, where: s.repository == ^name and s.number == ^number))
    :ok
  end
end
