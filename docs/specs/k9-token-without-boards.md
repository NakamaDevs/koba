# K9: Read tickets with a token that has no board access

Issue: #19. Release: `v0.5.1`. State: built. This spec was written on 2026-12-25, after
the code. Its criteria were in K7 before.

## Goal

A GitHub token can have no `read:project` scope. A missing board status must not hide the
tickets of a repository.

## Decisions

1. **Koba reads again without the board** when GitHub refuses only the board fields. The
   log names the missing scope.
2. **The board status is then not known.** Git gives the step (K6), and Koba does not
   guess a state.
3. **Another error stays an error.** The last good tickets stay (K1).
4. **The setup also reads completed Linear projects,** and keeps those that still have
   open issues.

## Criteria

```gherkin
Scenario: K9-AC1 A GitHub token without access to project boards
  Given the token has no "read:project" scope
  When Koba reads a repository
  Then the tickets load without a board status, and the log says why
```

```gherkin
Scenario: K9-AC2 A completed Linear project with open issues
  When setup reads the projects of the Linear workspace
  Then this project is in the result
```

## Proof

| Criterion | Level |
|---|---|
| AC1, AC2 | Unit with a stub server, and a run with a real token without the scope |
