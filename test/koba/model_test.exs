defmodule Koba.ModelTest do
  use Koba.DataCase, async: false

  import Koba.AgentFixture

  alias Koba.{Model, Work}

  @command ["claude", "--print", "--output-format", "json", "--system-prompt", "Grüße ✓"]
  @permitted ~w(HOME USER LOGNAME SHELL PATH LANG LC_ALL TMPDIR TERM)
  # Shells set these by themselves.
  @shell ~w(PWD OLDPWD SHLVL _ __CF_USER_TEXT_ENCODING)

  setup do
    root = agents!()
    :ok = Work.save_setting(place: "rex")
    %{root: root}
  end

  defp hold(root), do: File.write!(Path.join(root, "hold"), "")
  defp run(options \\ []), do: Model.run("plan-repo", @command, "The idea", options)
  defp folders(root), do: Path.wildcard(Path.join(root, "home/.koba/models/*"))
  defp log(root), do: read(root, "rex.log")

  defp working(root) do
    wait_until(fn ->
      match?({:ok, "" <> _}, File.read(Path.join(root, "model.pid"))) and
        read(root, "model.pid") != "" and read(root, "terminal") =~ "Grep"
    end)

    root |> read("model.pid") |> String.trim()
  end

  defp gone?(pid), do: elem(System.cmd("kill", ["-0", pid], stderr_to_stdout: true), 1) != 0

  test "K20-AC3 K20-AC4 K20-AC7 the terminal shows the work, and then it closes", %{root: root} do
    hold(root)
    task = Task.async(fn -> run() end)
    working(root)

    screen = read(root, "terminal")
    assert screen =~ "the spec first ✓\nand then\n"
    assert screen =~ "→ Read docs/spec.md"
    assert screen =~ "→ Grep def run lib"
    refute screen =~ "CONTENT OF THE FILE"
    refute screen =~ ~r/[^\P{Cc}\n\t]/u

    names = root |> read("report.env") |> String.split("\n", trim: true)
    assert "PATH" in names
    assert names -- (@permitted ++ @shell) == []

    [folder] = folders(root)
    assert Bitwise.band(File.stat!(folder).mode, 0o777) == 0o700

    File.rm!(Path.join(root, "hold"))
    assert {output, 0} = Task.await(task)
    assert %{"result" => "All good"} = Jason.decode!(output)
    assert read(root, "report.args") =~ "Grüße ✓"
    assert read(root, "report.prompt") == "The idea"

    wait_until(fn -> folders(root) == [] end)
    assert log(root) =~ "block close -s session:1 block:1\n"
    assert log(root) =~ "kill session:1\n"
  end

  test "K20-AC7 an error, and a session with another terminal", %{root: root} do
    File.write!(Path.join(root, "break"), "")
    File.write!(Path.join(root, "other"), "")
    assert {"It broke\n", 1} = run()
    wait_until(fn -> folders(root) == [] end)
    assert log(root) =~ "block close -s session:1 block:1\n"
    refute log(root) =~ "kill"
  end

  test "K20-AC5 the time limit ends the model", %{root: root} do
    hold(root)
    assert {_, 124} = run(timeout: 1)
    pid = root |> read("model.pid") |> String.trim()
    wait_until(fn -> gone?(pid) and folders(root) == [] end)
  end

  test "K20-AC7 a stop ends the model, also when Rex does not answer", %{root: root} do
    hold(root)
    File.write!(Path.join(root, "down"), "")
    caller = spawn(fn -> run() end)
    pid = working(root)
    Process.exit(caller, :kill)
    wait_until(fn -> gone?(pid) end)

    # Only the session stays, for the next start of Koba.
    [folder] = folders(root)
    wait_until(fn -> log(root) =~ "block close" and File.ls!(folder) == ["session"] end)
  end

  test "K20-AC8 the owner closes the session", %{root: root} do
    hold(root)
    task = Task.async(fn -> run() end)
    pid = working(root)
    System.cmd("kill", ["-HUP", read(root, "terminal.pid")])
    assert {:error, "The Rex session closed" <> _} = Task.await(task)
    wait_until(fn -> gone?(pid) and folders(root) == [] end)
  end

  test "K20-AC9 the model ends with Koba", %{root: root} do
    hold(root)
    folder = Path.join(root, "home/.koba/models/test")
    File.mkdir_p!(folder)
    koba = Port.open({:spawn_executable, System.find_executable("sleep")}, args: ["60"])
    {:os_pid, koba} = Port.info(koba, :os_pid)
    Model.request(folder, "plan-repo", @command, "The idea", koba: koba)
    rex = Application.get_env(:koba, :rex)
    System.cmd(rex, ["new", "x", "--", "perl", Model.program(), folder])

    pid = working(root)
    System.cmd("kill", [to_string(koba)])
    wait_until(fn -> gone?(pid) end)
  end

  test "K20-AC9 a start closes only the sessions of a Koba that ended", %{root: root} do
    other = Port.open({:spawn_executable, System.find_executable("sleep")}, args: ["60"])
    {:os_pid, other} = Port.info(other, :os_pid)

    [old, reused, here, there] =
      for name <- [
            "99999999-FriDec2610000020261",
            "#{other}-FriDec2610000020001",
            Model.owner(System.pid()),
            Model.owner(other)
          ] do
        folder = Path.join(root, "home/.koba/models/#{name}.1")
        File.mkdir_p!(folder)
        File.write!(Path.join(folder, "session"), "session:#{name}\nblock:1")
        folder
      end

    File.write!(Path.join(root, "down"), "")
    Model.recover()
    assert length(folders(root)) == 4

    File.rm!(Path.join(root, "down"))
    Model.recover()
    assert Enum.sort(folders(root)) == Enum.sort([here, there])
    assert log(root) =~ "kill session:#{Path.basename(old, ".1")}\n"
    assert log(root) =~ "kill session:#{Path.basename(reused, ".1")}\n"
    refute log(root) =~ Path.basename(here, ".1")
    refute log(root) =~ Path.basename(there, ".1")
  end

  test "a short and safe name" do
    assert Model.name("plan", "koba") == "plan-koba"
    assert Model.name("review", "Café & Té: $(x)") == "review-cafe-te-x"
    assert Model.name("review", "日本") == "review"
    assert Model.name("review", nil) == "review"
    assert String.length(Model.name("review", String.duplicate("long ", 50))) <= 48
  end
end
