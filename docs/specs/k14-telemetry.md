# K14: The history of each run, and warnings

Issue: #25. Release: `v0.10.0`. State: built. The owner asked for this on 2026-12-26.

## Goal

The owner sees every run with its logs, its trace, and its metrics. Koba tells the owner when
a task gets slower, gets worse, or is stuck.

## Decisions

1. **Koba keeps every run** and its logs in its own database. It sends no telemetry to a
   service. This replaces the limit of 50 runs in K12.
2. **A trace is a tree of spans,** as in OpenTelemetry: the run, each project, and each piece of
   work, with its start and its end. The log of a span grows while its program runs.
3. **A log has at most the last 200,000 characters.** Koba removes text that looks like a key.
4. **Metrics come from the spans:** the time of a run, the time of each check, the failures, and
   the tokens and the cost that `claude` gives. With a subscription, the cost is an estimate.
5. **A warning is about a change,** compared with the last 20 good runs of the same work:

   | Kind | When |
   |---|---|
   | slower | At least 5 good runs, and more than 1.5 times their median, and 20 seconds more |
   | worse | A check fails that passed the last time, a review fails, or a read fails twice |
   | stuck | A program writes nothing for 10 minutes. A run takes more than 3 times its median, and 10 minutes. A read is late by 3 times its interval |

6. **One warning for each problem.** It closes by itself when the work is good again, or when
   the owner closes it.
7. **A new warning is a notification of macOS** on the computer that runs Koba. Discord stays
   off (#23).
8. **The time that the computer sleeps does not count** as stuck.

## Criteria

```gherkin
Scenario: K14-AC1 Every run stays
  Given 60 runs of a task
  Then the page shows the last 20, and "Show more" shows the others
```

```gherkin
Scenario: K14-AC2 The trace and the log
  Given a review that runs a check
  Then I see the check in the trace, below its project, with its start and its time
  And I can open its log while the check still runs
```

```gherkin
Scenario: K14-AC3 The metrics
  Given some runs
  Then I see the time of each run, the usual time and the failures of each check, and the
  tokens of the reports
```

```gherkin
Scenario: K14-AC4 Slower
  Given 5 good runs of 60 seconds
  When a run takes 100 seconds
  Then Koba gives one "slower" warning
  And the warning closes after a run of 60 seconds
```

```gherkin
Scenario: K14-AC5 Worse
  Given a check that passed
  When it fails two times
  Then Koba gives one "worse" warning, and it closes when the check passes
```

```gherkin
Scenario: K14-AC6 Stuck
  Given a check that wrote nothing for 11 minutes
  Then Koba gives one "stuck" warning, also when the run did not end
```

```gherkin
Scenario: K14-AC7 The notification
  When Koba gives new warnings
  Then the computer shows one notification with the name of the task
```
