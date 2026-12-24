# K6: Show every repository, not only one

State: built. The owner asked for this on 2026-12-24.

## Goal

Koba works for each repository of the owner. Home shows what is pressing in all
of them. From a repository, one step goes to its tickets, for one repository or
for a selection.

## Decisions

1. **No list to maintain.** Koba reads the tickets of each repository of the
   configured GitHub owners that has open issues and is not archived.
2. **Three pages, in this order:** Home, Repositories, Tickets.
3. **The filter is in the address** (`/tickets?repos=owner/one,owner/two`), so a
   selection can be a bookmark. A saved name for it comes later (issue 9).
4. **A repository has two targets,** each with an icon: its tickets in Koba, and
   GitHub. The name opens Koba. A right-click on the name shows both.
5. **A repository that uses Linear says so.** Koba finds this in
   `.nakama/repository.toml`. It cannot read those tickets yet (issue 7).
6. **A ticket with no board status gets its step from Git.** Its state is still
   "unknown", because a board can have other names (issue 8).
7. **Koba compares with the default branch of the clone,** `origin/HEAD`, and
   uses `origin/main` when the clone does not have it.

## Criteria

```gherkin
Scenario: K6-AC1 See what is pressing in all repositories
  Given two repositories have a ticket that waits for me
  When I open Home
  Then I see both tickets, each with the name of its repository
  And I see the tickets with work that is only on this computer
```

```gherkin
Scenario: K6-AC2 Show the tickets of selected repositories
  Given three repositories have open tickets
  When I open the tickets of two of them
  Then I see only the tickets of these two
  And I can add or remove a repository
```

```gherkin
Scenario: K6-AC3 Go from a repository to its tickets
  When I open "Repositories"
  Then each repository has a link to its tickets in Koba and a link to GitHub
  And I can select more than one and open them together
```

```gherkin
Scenario: K6-AC4 Tell two tickets with the same number apart
  Given two repositories have a ticket 1
  When I open each ticket
  Then I see the ticket of the correct repository, with its own local work
```

```gherkin
Scenario: K6-AC5 Say why a repository has no tickets
  Given a repository uses Linear
  When I open its tickets
  Then I see that Koba cannot read Linear yet, and the Linear project
```
