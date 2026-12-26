# K4: Show how near a ticket is to its end

Issue: #2. Release: `v0.1.0`. State: built. The owner asked for this on 2026-12-24.

## Goal

Each ticket shows a step from 1 to 20. Step 1 is the backlog. Step 20 is
published and reported: that is the only "done".

## The steps

| Step | Name | Koba sees it from |
|---|---|---|
| 1 | Backlog | `Todo` |
| 2 | Triage | not visible yet |
| 3 | Requirements and spec | `Needs spec` |
| 4 | Questions | `Awaiting decision`, `Account setup`, `Budget approval` |
| 5 | Plan | not visible yet |
| 6 | Started | `In Progress` and no other evidence |
| 7 | Tests and code | Changed files in a worktree |
| 8 | Committed on a branch | A commit that is not merged |
| 9 | Local checks | not visible yet |
| 10 | Review | `In review` |
| 11 | Corrections | not visible yet |
| 12 | Push to main | `Push queue`, or merged work before main (K11) |
| 13 | On main | Merged pull requests, or a commit in main that names the ticket |
| 14 | Automated tests | `Automated testing` |
| 15 | Test by a person | `Manual testing` |
| 16 | Release | `Awaiting release` |
| 17 | Deploy | `Awaiting deploy`, `Deploy hold` |
| 18 | Store approval | `Approval process` |
| 19 | Acceptance on the real system | `In QA`, or merged work in a production tag (K11) |
| 20 | Published and reported | `Done`, or a closed issue (K1, decision 13) |

## Decisions

1. **The number is the step that the ticket is at now**, not the last step that
   is complete.
2. **The board status is the first source.** `Todo`, `In Progress`, and a status
   such as `Blocked` do not name a step. For these, Koba uses Git.
3. **Work that is not in main is stronger than a commit in main**, because a
   ticket can have more than one part.
4. **The ticket page says why** Koba selected the step.
5. **The step is not an estimate of time.**

## Criteria

```gherkin
Scenario: K4-AC1 Show the step of a ticket
  Given a ticket with the board status "Manual testing"
  When I open the ticket list
  Then the ticket shows "15/20" and a progress bar
```

```gherkin
Scenario: K4-AC2 Use the local work when the board does not name a step
  Given a ticket with the board status "Todo"
  And a branch of the ticket has a commit that is not in main
  When I open the ticket list
  Then the ticket shows "8/20"
```

```gherkin
Scenario: K4-AC3 Show all steps and the reason
  When I open a ticket
  Then I see the 20 steps
  And the current step has a mark
  And I see why Koba selected it
```

```gherkin
Scenario: K4-AC4 Admit an unknown step
  Given a ticket with a board status that Koba does not know
  When I open the ticket list
  Then the ticket shows no step
```

## Proof

| Criterion | Level |
|---|---|
| AC1, AC2, AC4 | Unit, for each board status |
| AC1, AC2, AC3 | LiveView test, and a run in a real browser |
