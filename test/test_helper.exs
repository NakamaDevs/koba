# In a worktree, Git gives its hooks GIT_DIR, and the tests of the `pre-push` hook would then
# write to the real repository in place of their temporary ones.
for {"GIT_" <> _ = name, _} <- System.get_env(), do: System.delete_env(name)

# The two halves of `mise run verify` count from the same number, so each one has its own
# folder for temporary files.
folder = Path.join(System.tmp_dir!(), "koba-test-#{System.pid()}")
File.mkdir_p!(folder)
System.put_env("TMPDIR", folder)
ExUnit.after_suite(fn _ -> File.rm_rf(folder) end)

ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(Koba.Repo, :manual)
