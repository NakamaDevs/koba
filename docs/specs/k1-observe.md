# K1: Show the real state of each ticket

Issue: #15. Release: `v0.1.0`. State: built. Later specs changed three parts: Koba reads
more than one repository (K6), it reads Linear (K7), and it also looks at pull requests
(K10).

## Goal

Koba reads one GitHub repository and shows the real state of each open ticket.
One list, "Waiting for you", shows each action that a person must do.

## Scope

- Read open issues, comments, labels, issue types, project status, releases,
  and commits that name an issue.
- Infer one state for each issue, with the evidence for it.
- Keep the state in PostgreSQL through one durable Jido agent for each issue.
- Show the result on a local web page.

Not in scope: a write to the tracker, a model call, a coding agent run, and
sign-in. The page listens on loopback only. The README says how to share it on a private
network (#20).

## Decisions

1. **Rules, not a model.** Each state comes from a named rule and quotes its
   evidence. A model can improve this in 0.2.
2. **`unknown` is a valid answer.** Koba does not guess.
3. **The start date is the date of the evidence**, not the date of the read.
4. **The first repository was `NakamaDevs/atode`**, read only (owner,
   2026-12-24).
5. **Tests use synthetic issues.** Real issue text stays out of this
   repository.
6. **Jido stays at the edge.** The rules are plain Elixir modules with no Jido
   import, because Jido 3 is a beta.
7. **The board status is stronger than free text.** Since 2026-12-23, Atode has
   a status for each kind of wait, and a wait comment starts with
   `**Blocked, <date>. Waits on: <who or what>.**`. Koba uses both. The text
   rules apply only to `In Progress`. An unknown status gives `unknown`.

## Criteria

```gherkin
Scenario: K1-AC1 Show a ticket that waits for a person
  Given an open issue whose release exists
  And its last status names a check on the owner's phone
  When the service reads the repository
  Then the ticket state is "accepting"
  And "Waiting for you" shows the check and its start date
```

```gherkin
Scenario: K1-AC2 Admit an unknown state
  Given an issue that is In Progress and has no comment, branch, or commit
  When the service reads the repository
  Then the ticket state is "unknown"
  And the service does not guess a state
```

```gherkin
Scenario: K1-AC3 Write nothing
  Given the service runs in observe mode
  When it reads the repository
  Then it sends no write request to the tracker
```

```gherkin
Scenario: K1-AC4 Keep state after a restart
  Given a ticket in the state "accepting"
  When the service stops and starts again
  Then the ticket state is "accepting"
  And the start date did not change
```

```gherkin
Scenario: K1-AC5 Show a ticket that waits for a release
  Given an open issue whose last status names a component version
  And no release tag exists for that version
  When the service reads the repository
  Then the ticket state is "releasing"
  And the ticket names the missing version
```

```gherkin
Scenario: K1-AC6 Show the evidence for a state
  Given a ticket with a state other than "unknown"
  When I open the ticket
  Then I see the rule, the quoted text, and a link to its source
```

```gherkin
Scenario: K1-AC7 Keep the last state when GitHub does not answer
  Given a ticket with a saved state
  When GitHub returns an error
  Then the ticket state did not change
  And the page shows the time of the last good read
```

```gherkin
Scenario: K1-AC8 Use the board status and the wait line
  Given an open issue with the board status "Manual testing"
  And a comment that starts with "Blocked, 2026-12-23. Waits on: the owner, a check on the phone."
  When the service reads the repository
  Then the ticket state is "accepting"
  And "Waiting for you" shows "the owner, a check on the phone"
  And the start date is the date when the board status changed
```

## Proof

| Criterion | Level |
|---|---|
| AC1, AC2, AC5, AC8 | Unit, and a run on Atode compared with a manual list of 23 tickets |
| AC3 | Unit: the client has one public function, and a stub server receives only the read query |
| AC4 | Integration with PostgreSQL, and a real restart of the service |
| AC6, AC7 | LiveView test |
