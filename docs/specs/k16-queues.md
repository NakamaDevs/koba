# K16: Queues and dry runs

Issue: #27. Release: `v0.12.0`. State: built. The owner asked for this on 2026-12-26.

## Goal

A review does much work at the same time, but the computer and the page stay quick.

## Decisions

1. **Each kind of work has its own queue** with a number of places:

   | Queue | Work | Places |
   |---|---|---|
   | `checks` | The checks of a repository | A third of the cores, 2 at least |
   | `network` | Copies and packages | 6 |
   | `model` | Reports | 4 |
   | `discord` | Messages | 2, because Discord limits them |

2. **A check starts only when the processor has free time.** Koba measures it for one second
   before each check, and starts the check below 85%. It measures again every 5 seconds. After 5
   minutes one check starts anyway, so that a run always ends. The programs of a check run with
   a low priority (`nice`). The load average is not a good measure: on macOS it was 33, with a
   third of the processor free.
3. **One copy, one user.** Two projects can have the same repository. The first one runs its
   checks, and the others of the same run get this result.
4. **The time in a queue is not the time of a check.** The trace shows it as its own part, so the
   warnings of K14 compare only the work.
5. **Runs wait too.** Up to 3 runs go at the same time. A second start of the same task, or a step
   by hand in a run that works, waits. The page shows what waits, and can remove it. A restart
   of Koba empties this list.
6. **The page sends less.** The parts of a project in the trace, and the report and checks of a
   project, come only when they are open.

7. **"Publish to Discord" has a dry run.** It checks the token, the thread, and the delivery, and
   makes the exact message, but it sends nothing. The state is "dry run", not "done", so the
   report can still go out. The page and the trace keep the message.

## Criteria

```gherkin
Scenario: K16-AC1 A quick kind of work does not wait for a slow kind
  Given that all places of "checks" are in use
  Then a piece of work of "network" starts at once

Scenario: K16-AC2 The places
  Given 2 places and 3 pieces of work
  Then the third starts when one of the first two ends, also when it ends with an error

Scenario: K16-AC3 The processor
  Given a processor with work over the limit
  Then no check starts, and other work starts
  When it has less work
  Then the check starts

Scenario: K16-AC4 One repository of two projects
  When a run has two projects with the same repository
  Then its checks run one time, and both projects have the result

Scenario: K16-AC5 A second run
  Given a task that runs
  When I start it again
  Then it is in the list of what waits, one time, and starts after the first one
  And another task starts at once

Scenario: K16-AC7 A dry run
  When I start a dry run of "Publish to Discord"
  Then I see the message and its thread, and Oshaberi got no message
  And I can still publish the report

Scenario: K16-AC6 A light page
  Given a run with projects
  Then the page has the projects, without the parts and the output of each one
  When I open a project
  Then the page shows them
```
