# K3: Show each repository and the local work

Issue: #1. Release: `v0.1.0`. State: built. The owner asked for this on 2026-12-24.

## Goal

Koba shows each repository of the workspace, its activity, and its open issues.
For each ticket, Koba shows the work that is only on this computer.

## Decisions

1. **The disk and `.meta` together give the list.** `.meta` is the file of the
   `meta` tool. It was not complete on 2026-12-24, so Koba also reads the disk.
2. **Parent and child come from the folders.** The parent of a repository is the
   nearest repository above it. A Git submodule is a child too. A worktree is
   not a repository: Koba counts it for its repository.
3. **A repository of the workspace owner that is not on this computer is shown**,
   with "GitHub only".
4. **Order:** most commits in 30 days first, then the last activity. A child
   repository stays below its parent.
5. **Commits in 30 days** is the higher of two numbers: the commits on local
   branches, and the commits on the default branch on GitHub. Remote branches do
   not count, because a fork would show the work of other people.
6. **Koba changes nothing on disk.** It does not run `git fetch`. "Not in main"
   compares with the last `origin/main` that somebody fetched.
7. **The counts are GitHub issues.** The Tickets page also has Linear issues (K7).
8. **Lucide is the icon set**, because shadcn uses it. An icon always has a text.
9. **Each state has its own color.** This is the one exception to the rule in K2
   about theme variables.

## Criteria

```gherkin
Scenario: K3-AC1 Show parents and children
  Given a workspace repository with a child repository
  And the child has a submodule
  When Koba reads the workspace
  Then the child is below the workspace
  And the submodule is below the child
  And a worktree is not in the list
```

```gherkin
Scenario: K3-AC2 Show the most active repository first
  Given two repositories with a different number of commits in 30 days
  When I open "Repositories"
  Then the repository with more commits is first
```

```gherkin
Scenario: K3-AC3 Show the counts of GitHub
  Given a repository with open issues on GitHub
  When I open "Repositories"
  Then I see its open issues and open pull requests
  And I see the totals of all repositories
```

```gherkin
Scenario: K3-AC4 Keep the counts when GitHub does not answer
  Given Koba read the counts before
  When GitHub returns an error
  Then the last counts stay
  And the page shows the time of the last good GitHub read
```

```gherkin
Scenario: K3-AC5 Show the local work of a ticket
  Given a branch "feat/GH-7-example" with a commit that is not in main
  And its worktree has a changed file
  When I open the ticket list
  Then the ticket 7 shows 1 commit and 1 changed file
  And the page of the ticket shows the folder and the branch
```

```gherkin
Scenario: K3-AC6 Show what a ticket waits for
  Given a ticket that waits for a person
  When I open the ticket list
  Then "Waits for" shows an icon with the text "person" below it
```

```gherkin
Scenario: K3-AC7 Show a color for each state
  When I open the ticket list
  Then each state has a badge with its own color
```

## Proof

| Criterion | Level |
|---|---|
| AC1, AC5 | Integration with real Git repositories in a temporary folder |
| AC2, AC3, AC4, AC6 | LiveView test, and a run in a real browser with the real workspace |
| AC7 | Unit, and a run in a real browser |
