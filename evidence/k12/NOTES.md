# K12 evidence, 2026-12-26

Checked on one computer, with the real workspace, in Chrome. The names of projects are not
here, because the workspace is private.

| Criterion | Proof |
|---|---|
| K12-AC1 | `tasks_live_test.exs`. In Chrome: two reviews and four reads, with their next times |
| K12-AC2 | `tasks_live_test.exs`. In Chrome: "Run now" started a daily review of 16 projects |
| K12-AC3 | `tasks_live_test.exs`. In Chrome: each project moved through its steps without a reload |
| K12-AC4 | `schedule_test.exs`, `tasks_test.exs` |
| K12-AC5 | `checks_test.exs`, `command_test.exs` |
| K12-AC6 | `tasks_test.exs`. In the real run, each publish step was skipped |
| K12-AC7 | `command_test.exs`, `tasks_test.exs`. In Chrome: "Stop" ended a weekly review after 20 s, and no program of it was left |
| K12-AC8 | `tasks_test.exs`, `tasks_live_test.exs` |

## What the real run changed

- The first run took 88 seconds and wrote 6 reports. It found one real error in a repository.
- Two more checks failed only because the new copy had no packages. Koba now gets the Elixir
  and Dart packages first.
- The last steps said "running" before a project was in them. They now say "waiting".

## Models

`claude --print --tools "" --safe-mode --strict-mcp-config` said that it had 0 tools.
`codex exec --ignore-user-config --disable shell_tool` still had connectors, such as mail and
chat. This is why a review accepts only Claude models.
