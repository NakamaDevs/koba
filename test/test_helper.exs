# The two halves of `mise run verify` count from the same number, so each one has its own
# folder for temporary files.
folder = Path.join(System.tmp_dir!(), "koba-test-#{System.pid()}")
File.mkdir_p!(folder)
System.put_env("TMPDIR", folder)
ExUnit.after_suite(fn _ -> File.rm_rf(folder) end)

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(Koba.Repo, :manual)
