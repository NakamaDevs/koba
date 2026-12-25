# K8: Read only the tickets that matter now

Issue: #18. Release: `v0.5.0`. State: built. This spec was written on 2026-12-25, after
the code. Its criteria were in K7 before.

## Goal

A Linear workspace can have thousands of open tickets, and more projects than
`koba.json` names. Koba shows the tickets that somebody works on, and the page stays
fast.

## Decisions

1. **`linear.tickets` is `"all"` or `"active"`.** Active means the current cycle and the
   tickets that somebody started. The default is `"all"`.
2. **Local work also selects a ticket.** Koba reads each number that a branch or a
   worktree has, a hundred at a time, also when no repository in the file has the
   project of that ticket.
3. **A ticket that a number found goes to the repositories with that work.**
4. **`skip_folders` names folders that are not a part of the workspace.** Nothing below
   them is on a page.
5. **Tickets shows the first 150 tickets,** with a link to all of them. Those that
   nobody started are last.

## Limits

- With `"active"`, a ticket that is not in the cycle, that nobody started, and that has
  no local work is not on a page.

## Criteria

```gherkin
Scenario: K8-AC1 A workspace with thousands of tickets
  Given the file has "tickets": "active"
  When Koba reads Linear
  Then it reads the current cycle and the started tickets only
```

```gherkin
Scenario: K8-AC2 A branch whose project is not in the file
  Given a branch has the name "fix/app-9-example" and the project of APP-9 is not in the file
  When Koba reads the repository of this branch
  Then APP-9 is there, with its local work
```

```gherkin
Scenario: K8-AC3 Folders of another workspace
  Given "skip_folders" has "archive"
  Then no repository below "archive" is on a page
```

## Proof

| Criterion | Level |
|---|---|
| AC1 | Unit with a stub server |
| AC2 | Unit with a stub server, and integration with a real Git repository |
| AC3 | Integration with real folders |
