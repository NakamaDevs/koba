defmodule Koba.Tasks.WriterTest do
  use ExUnit.Case, async: true

  alias Koba.Tasks.Writer

  test "the model gets no tools" do
    command = Writer.command("claude-opus-5-6")
    assert ["--tools", ""] = Enum.slice(command, Enum.find_index(command, &(&1 == "--tools")), 2)
    assert "--strict-mcp-config" in command
    assert "--safe-mode" in command
  end

  test "reads the answer of the program" do
    assert {:ok, "All good"} =
             Writer.answer({~s(a warning\n{"is_error":false,"result":"All good"}\n), 0})

    assert {:error, "No login"} = Writer.answer({~s({"is_error":true,"result":"No login"}), 1})
    assert {:error, "The model gave no answer" <> _} = Writer.answer({"", 124})
    assert {:error, "The model failed: text"} = Writer.answer({"text", 1})
  end

  test "K20-AC8 K20-AC10 gives the reason when there is no session" do
    assert Writer.answer({:error, "The session closed"}) == {:error, "The session closed"}
    assert Writer.metrics({:error, "The session closed"}) == %{}
  end

  test "K14-AC3 reads the tokens and the cost" do
    answer =
      ~s({"usage":{"input_tokens":2,"cache_read_input_tokens":8,"output_tokens":5},"total_cost_usd":0.1})

    assert Writer.metrics({answer, 0}) ==
             %{"input tokens" => 10, "output tokens" => 5, "cost in USD" => 0.1}

    assert Writer.metrics({"text", 1}) == %{}
  end
end
