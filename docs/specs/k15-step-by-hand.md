# K15: Run one step by hand

Issue: #26. Release: `v0.11.0`. State: built. The owner asked for this on 2026-12-26.

## Goal

A step that a review skipped can still run, for one project or for all. The workflow then says
that a person started it. It does not say "skipped" any more.

## Decisions

1. **The step runs in the same run.** The other steps keep their results. The time of the run
   stays the time of the first work, so the metrics stay correct.
2. **The step says "by hand", with the time and the state that it had before.** The trace has a
   part for each start by hand.
3. **"Write the report" reads Linear again,** for the period of the run, and uses the checks that
   the run has.
4. **"Publish to Discord" needs a report and a confirmation.** The page first shows each project
   and its thread. The schedule never publishes: that decision is in #23.
5. **Koba publishes through Oshaberi.** `discord.threads` in `koba.json` has the thread of each
   project. Koba finds the thread in the list that Oshaberi gives. A project without a thread
   there is not published, and never goes to another channel.
6. **No report goes out twice.** The key of a message comes from the run, the project, and the
   text. A step is "done" only when Oshaberi says `delivered`. When it is not sure, Koba says so.
7. **The token is `OSHABERI_API_TOKEN` in `mise.local.toml`.** It can be a reference to
   1Password. Koba reads it one time at the start, and without an approval it starts without
   the token. The page says when it is missing.

```json
"discord": {"url": "https://oshaberi.example.com", "guild": "123",
            "threads": {"Example project": "456"}}
```

## Criteria

```gherkin
Scenario: K15-AC1 A skipped step of one project
  Given a run that is done, with a project whose report is "skipped"
  When I start this step for this project
  Then the project has a report, and the step says "by hand" and "before: skipped"
  And the other projects did not change
```

```gherkin
Scenario: K15-AC2 All skipped projects of a step
  When I start the step on its card
  Then it runs for each project that skipped it, and not for those that are done
```

```gherkin
Scenario: K15-AC3 Publish only after a confirmation
  Given a report and a thread
  When I press the button of "Publish to Discord"
  Then I see the project and its thread, and Koba sent nothing
  When I confirm
  Then the step is "done" after Oshaberi says that the message is delivered
```

```gherkin
Scenario: K15-AC4 What stops a publication
  Given no token, no report, or no thread that Oshaberi has
  Then Koba sends nothing and says what is missing
```

```gherkin
Scenario: K15-AC5 A message that is not certain
  When Oshaberi says "uncertain"
  Then the step is an error that says to look at the thread first
```

```gherkin
Scenario: K15-AC6 The metrics stay
  When a step runs by hand some hours later
  Then the time of the run does not change, and Koba does not say "stuck"
```
