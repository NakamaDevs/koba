# K5: Show what finished tickets left on this computer

Issue: #4. Release: `v0.2.0`. State: built. The owner asked for this on 2026-12-24.

## Goal

A section at the bottom of the ticket list shows the closed tickets that still
have worktrees or branches here, and says which ones are safe to clean. Koba
removes nothing. The clean-up comes later (#5).

## Decisions

1. **"Safe to clean" needs proof.** Git must answer each question: no commit that
   is missing in main, no changed file, and no program that runs in the folder.
   When Git or the system does not answer, the result is "check first".
   A merged pull request can also have the commits (K11).
2. **One bad part decides for the ticket.** The detail shows each part.
3. **Build output is measured apart**, because a build can make it again.
4. **Shared caches have their own card.** More than one worktree uses them, so
   they do not belong to a ticket. The list is in `config/config.exs`.
5. **Work with no ticket number in its name** has its own row.
6. **Koba measures every 30 minutes**, and not more often, because it reads the size of each file.

## Limits

- Koba does not list ignored files that are not build output, for example a
  local settings file. The clean-up must do that first.
- Git stashes are not in the list.
- "In use" means that the working folder of a program is in the worktree. A
  program that only has a file open there is not found.
- Docker volumes are listed by name, without a size.

## Criteria

```gherkin
Scenario: K5-AC1 Show a finished ticket with its leftovers
  Given a closed ticket has a worktree on this computer
  When I open the ticket list
  Then the ticket is in "Done, still on this computer", below the open tickets
  And I see its worktrees, branches, and size
```

```gherkin
Scenario: K5-AC2 Say that a ticket is safe to clean
  Given each commit of the ticket is in main
  And its worktrees have no changed file
  And no program runs in them
  When I open the ticket list
  Then the ticket shows "safe to clean"
```

```gherkin
Scenario: K5-AC3 Protect work that can be lost
  Given a worktree of a closed ticket has a changed file
  When I open the ticket list
  Then the ticket shows "check first" and the reason
```

```gherkin
Scenario: K5-AC4 Do not guess after an error
  Given Git does not answer for a worktree
  When I open the ticket list
  Then the ticket shows "check first"
```

```gherkin
Scenario: K5-AC5 Show what is shared
  When I open the ticket list
  Then I see the shared caches with their size
  And I see that they do not belong to one ticket
```
