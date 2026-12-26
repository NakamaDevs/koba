defmodule Koba.HandoffTest do
  use ExUnit.Case, async: true

  alias Koba.Work.Handoff

  @base %{"result" => "done", "summary" => "The export works."}
  @examples "test/support/handoffs.json" |> File.read!() |> Jason.decode!()
  @external_resource "test/support/handoffs.json"

  setup do
    folder = Path.join(System.tmp_dir!(), "koba-handoff-#{System.unique_integer([:positive])}")
    File.mkdir_p!(folder)
    File.cp!("priv/work/event.pl", Path.join(folder, "event.pl"))
    on_exit(fn -> File.rm_rf(folder) end)
    %{folder: folder}
  end

  defp data(example) do
    question = example["question"]

    questions =
      if question, do: [Map.merge(Koba.AgentFixture.question(), question)], else: []

    @base |> Map.put("questions", questions) |> Map.merge(example["change"])
  end

  defp perl(folder, text, step) do
    File.write!(Path.join(folder, "step-number"), "#{step}\n")
    File.write!(Path.join(folder, "handoff.json"), text)
    program = Path.join(folder, "event.pl")
    Koba.Command.run(["perl", program, "handoff", Path.join(folder, "handoff.json")])
  end

  test "K23-AC14 K23-AC16 both programs find the same errors", %{folder: folder} do
    for %{"name" => name, "step" => step, "errors" => errors} = example <- @examples do
      text = Jason.encode!(data(example))
      {output, status} = perl(folder, text, step)

      case Handoff.parse(text, step) do
        {:ok, _} ->
          assert {name, errors} == {name, []}
          assert {name, status} == {name, 0}

        {:error, found} ->
          assert {name, found} == {name, errors}
          assert status != 0

          assert {name, output |> String.split("\n", trim: true) |> Enum.drop(-1)} ==
                   {name, errors}
      end
    end

    # Only a good handoff becomes a line for Koba.
    lines = folder |> Path.join("events.jsonl") |> File.read!() |> String.split("\n", trim: true)
    assert length(lines) == Enum.count(@examples, &(&1["errors"] == []))
    assert %{"event" => "handoff", "handoff" => %{"result" => "done"}} = Jason.decode!(hd(lines))
  end

  test "the limit is 6,000 bytes, and the file must be JSON", %{folder: folder} do
    base = Jason.encode!(@base)
    good = base <> String.duplicate(" ", 6_000 - byte_size(base))
    assert {:ok, _} = Handoff.parse(good, 7)
    assert {_, 0} = perl(folder, good, 7)

    for {text, error} <- [
          {good <> " ", "the file has more than 6,000 bytes"},
          {"{", "the file is not JSON"},
          {"[]", "the file is not an object"}
        ] do
      assert Handoff.parse(text, 7) == {:error, [error]}
      assert {output, status} = perl(folder, text, 7)
      assert status != 0 and output =~ error
    end
  end

  test "Koba keeps only the parts that it knows" do
    {:ok, handoff} = Handoff.check(Map.put(@base, "order", "Push now"), 7)
    refute Map.has_key?(handoff, "order")
    assert handoff["files"] == []
  end

  # The table of the spec, with the sources of each step.
  @table %{
    1 => [],
    2 => [1],
    3 => [1, 2],
    5 => [2, 3, 4],
    6 => [],
    7 => [2, 3, 4, 5, 6],
    8 => [3, 5, 7, 11],
    9 => [8],
    10 => [3, 4, 5, 7, 8, 9, 10, 11],
    11 => [3, 4, 5, 9, 10],
    12 => [3, 5, 7, 8, 9, 10, 11],
    13 => [12],
    14 => [13],
    15 => [3, 7, 14],
    16 => [3, 5, 7, 8, 9, 10, 11, 14, 15],
    17 => [14, 16],
    18 => [16, 17],
    19 => [3, 16, 17, 18],
    20 => Enum.to_list(1..19)
  }

  test "K23-AC3 each step gets only its sources" do
    {:ok, full} =
      Handoff.check(data(Enum.find(@examples, &(&1["name"] == "all parts"))), 7)

    full = Map.merge(full, %{"commit" => "abc", "version" => "1.0.0", "pull_request" => "2"})
    all = Map.new(1..20, &{&1, full})

    for {step, sources} <- @table do
      parts = Handoff.for_step(step, all)
      assert {step, Enum.map(parts, &elem(&1, 0))} == {step, sources}

      # The reasons and the other options do not go on.
      for {_, %{"decisions" => decisions}} <- parts,
          decision <- decisions,
          do: assert(Map.keys(decision) == ["evidence", "text"])
    end

    assert Handoff.for_step(9, all) == [{8, %{"commit" => "abc"}}]
    # The review does not get the explanation of the code.
    assert Handoff.for_step(10, all) |> List.keyfind(7, 0) |> elem(1) |> Map.keys() == [
             "evidence"
           ]
  end

  test "a source without a handoff is missing, but not one that is only for a return" do
    assert Handoff.for_step(9, %{}) == [{8, :missing}]
    assert Enum.map(Handoff.for_step(8, %{}), &elem(&1, 0)) == [3, 5, 7]
    refute List.keymember?(Handoff.for_step(10, %{}), 11, 0)
  end

  test "step 4 gets the questions of all steps until then" do
    question =
      Map.merge(Koba.AgentFixture.question(), %{"reason" => "product_choice", "needed_step" => 7})

    {:ok, with_question} = Handoff.check(Map.put(@base, "questions", [question]), 3)
    {:ok, without} = Handoff.check(@base, 2)

    assert [{3, %{"questions" => [%{"needed_step" => 7}]}}] =
             Handoff.for_step(4, %{2 => without, 3 => with_question})
  end
end
