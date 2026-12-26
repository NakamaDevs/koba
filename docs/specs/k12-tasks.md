# K12: See, start, and schedule tasks

Issue: #22. Release: `v0.8.0`. State: built, without publication. The owner asked for this
on 2026-12-26.

## Goal

Koba does work at fixed times: it reads the trackers, and it reviews each active project
every day and every week. The owner sees all these tasks on one page, opens the workflow of
each one, starts it by hand, and sees the step that it is at.

## Decisions

1. **Two kinds of task.** A *read* is one of Koba's own regular reads. A *review* comes from
   `tasks` in `koba.json`. Both are on the page Tasks, and both can start by hand.
2. **A review has four steps:** find the active projects, run the checks, write the report,
   and publish to Discord. Each project goes through the last three by itself, two projects
   at a time.
3. **Publication is not built.** Its step says so, and the report stays in Koba. It needs one
   test post that the owner approves. It then goes through Oshaberi.
4. **An active project** has a started status in Linear, or a ticket that changed in the
   period of the task. `"projects": "open"` selects all projects that are not finished.
   `skip_projects` has names that Koba must never review.
5. **The checks run in Koba's own copy** of the default branch, in the cache folder of the
   user. Koba fetches from GitHub with the login of `gh`. It does not touch the clones of the
   owner. A check is a `mise` task that the repository defines itself; a task that it does
   not have is not an error. Before the checks, Koba gets the Elixir and Dart packages of
   the copy, because a new copy has none.
6. **A check gets no secrets of Koba.** It gets only a short list of variables, such as
   `PATH` and `HOME`, and no SSH agent. It has a limit of 20 minutes.
7. **A failed check is a result, not an error of the task.** The report explains it.
8. **The model gets text and returns text.** It has no tools. Tickets, commits, and output
   are data, and the prompt says so. Koba removes text that looks like a key from the output.
   Only `claude` is possible now: `codex exec` keeps its connectors, such as mail, so a text
   in a ticket could make it send something.
   Since [K20](k20-models-in-rex.md), the model can run in a Rex session.
9. **With `only_changes`, a project with no change and no failed check gets no report.**
10. **The times are those of the computer.** A time that passed while Koba was off runs one
    time when Koba is back. A new or changed schedule starts with its next time.
11. **One review at a time.** A second one that is due waits. A start by hand says that
    another one runs.
12. **A stop ends the programs of the run.** A restart of Koba marks an open run as
    interrupted, and does not start it again.
13. **The page starts only what the file defines.** Koba has no sign-in, so nobody can enter
    a command, a prompt, or a project there. Each device that can open Koba can start, stop,
    and pause a task.

## Limits

- A project that is only on GitHub is not in a review yet.
- A check can fail because the copy is new, for example when it needs a local database.
- Koba keeps every run since K14.

## Format

```json
"tasks": [
  {
    "id": "daily-review",
    "name": "Daily review",
    "schedule": {"every": "day", "at": "09:00"},
    "projects": "started",
    "skip_projects": ["Example"],
    "checks": ["verify:quick"],
    "only_changes": true,
    "model": "claude-opus-5-6",
    "prompt": "Say what changed, what is at risk, and what is next."
  },
  {"id": "weekly-review", "name": "Weekly review",
   "schedule": {"every": "week", "on": "monday", "at": "10:00"}, "checks": ["verify"]}
]
```

## Criteria

```gherkin
Scenario: K12-AC1 All tasks on one page
  Given a review in koba.json
  When I open Tasks
  Then I see the review and the regular reads of Koba, each with its schedule, its next time, and its last run
```

```gherkin
Scenario: K12-AC2 Start by hand
  When I click "Run now" on a task
  Then a run starts, and the page of the task shows it without a reload
```

```gherkin
Scenario: K12-AC3 The step that a run is at
  Given a run with two projects, one in "Run the checks" and one that is complete
  When I open the task
  Then I see each step with its state, and the state of each project in each step
```

```gherkin
Scenario: K12-AC4 The schedule
  Given a daily task at 09:00, and Koba was off from 08:00 to 11:00
  When Koba is back
  Then the task runs one time
  And a task that is new at 11:00 waits until the next day
```

```gherkin
Scenario: K12-AC5 The checks do not touch the clone
  Given a repository with a mise task "verify" that fails
  Then the run shows the failed check and its output
  And the environment of the check has no key of Koba
```

```gherkin
Scenario: K12-AC6 Nothing goes to Discord
  When a review is complete
  Then each report is in Koba, and the last step says that publication is off
```

```gherkin
Scenario: K12-AC7 Stop and restart
  When I stop a run
  Then its programs end, and the run is "stopped"
  And a run that was open when Koba ended is "interrupted"
```

```gherkin
Scenario: K12-AC8 Pause
  When I pause a review
  Then its schedule does not start it, and "Run now" still does
```
