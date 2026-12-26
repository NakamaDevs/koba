defmodule Koba.CommandTest do
  use ExUnit.Case, async: false

  alias Koba.Command

  defp gone?(pid) do
    Enum.any?(1..50, fn _ ->
      {_, status} = System.cmd("kill", ["-0", pid], stderr_to_stdout: true)
      status != 0 or (:timer.sleep(100) && false)
    end)
  end

  test "gives the output, the errors, and the status" do
    assert {"one\ntwo\n", 3} = Command.run(["sh", "-c", "echo one; echo two >&2; exit 3"])
    assert {_, 127} = Command.run(["no-such-program"])
  end

  test "K12-AC5 a program gets no key of Koba" do
    System.put_env("KOBA_SYNTHETIC_KEY", "synthetic")
    on_exit(fn -> System.delete_env("KOBA_SYNTHETIC_KEY") end)

    {output, 0} = Command.run(["env"], env: [{"MORE", "yes"}])
    names = for line <- String.split(output, "\n", trim: true), do: hd(String.split(line, "="))

    assert "PATH" in names
    assert "MORE" in names
    refute "KOBA_SYNTHETIC_KEY" in names
    refute "SSH_AUTH_SOCK" in names
  end

  test "a time limit ends the program" do
    assert {_, 124} = Command.run(["sleep", "30"], timeout: 0)
  end

  test "K12-AC7 the programs end with the process that started them" do
    file = Path.join(System.tmp_dir!(), "koba-pid-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm(file) end)

    pid = spawn(fn -> Command.run(["sh", "-c", ~s(sleep 60 & echo $! > "#{file}"; wait)]) end)

    child =
      Enum.find_value(1..50, fn _ ->
        case File.read(file) do
          {:ok, text} when text != "" -> String.trim(text)
          _ -> :timer.sleep(100) && nil
        end
      end)

    assert child
    Process.exit(pid, :kill)
    assert gone?(child)
  end
end
