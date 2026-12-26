# K1: Show the real state of each ticket

Issue: #15. Release: `v0.1.0`. State: built. Later specs changed three parts: Koba reads
more than one repository (K6), it reads Linear (K7), and it also looks at pull requests
(K10). Issue #38 corrected the rules for a state: decisions 8 to 14, and AC9 to AC14.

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

The next decisions are of the agent that corrected #38. Each one is easy to change.

8. **The first of these sources gives the state:**

   | Source | State |
   |---|---|
   | The issue is closed, or its board status is `Done` | `done`, and it waits for nobody |
   | An open question of its agent (K21) | `waiting answer`, for a person |
   | Its active agent | from the table in decision 9 |
   | The board status, and then the text | as decision 7 says |

   A closed issue wins over an open question, because the work is complete. The callout with the
   question stays on the page.
9. **For an active agent, the step on the page gives the state.** Koba reads this step and the state
   of the agent, not its message.

   | Step | State |
   |---|---|
   | 1 to 5 | `clarifying` |
   | 6 to 9 | `building` |
   | 10 to 14 | `verifying` |
   | 15, 19, and 20 | `accepting` |
   | 16 to 18 | `releasing` |

   While the agent works, the ticket waits for the agent. When it stopped without a question, the
   ticket waits for a person, because the page says "your turn". An agent that stopped at step 20
   gives `done`.
10. **The pages use the agent at once.** The saved state has only the board and the text. Each page
    adds the agent when it shows the ticket, so it does not wait for the next read of GitHub. Home
    and "Waiting for you" use the same state as the badge.
11. **The text of an issue is a requirement, not a question.** Only a comment can ask the owner, with
    one exception: a sentence of the text that starts with the wait of this ticket, such as "This
    ticket waits for the owner". A text that names a released version reports work, so there all the
    forms of a comment count, and the state is `accepting`, as before.
12. **The words "open" and "left" need a form that says a wait:** "stays open until the owner",
    "Open: the owner", "open questions for the owner", or "left for the owner". The forms "waits
    for", "until", "needs", "requires", and "the owner must" stay as before.
13. **The list of closed issues from K5 says that an issue is closed.** Koba reads only open issues,
    so the saved state of a closed one stays old. An issue that is in the last read of the open ones
    is open, also when the list of closed ones is older. A closed ticket is at step 20.
14. **A ticket with the state `done` is after the other started tickets in the list.**

## Limits

- Koba reads the open and the closed issues every 30 minutes. In this time, a closed issue can have its
  old state.
- The list of closed issues has no reason, so an issue that was closed as "not planned" is also
  `done`. It has only repositories with an open issue, and for Linear only tickets that left work on
  this computer.
- A text rule can be wrong. A comment such as "The export needs the name of the owner" still looks
  like a wait.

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

```gherkin
Scenario: K1-AC9 The agent decides the state
  Given a ticket with an active agent, and a text or a board status that waits for the owner
  When the agent works
  Then the badge has the state of its step, and "Waiting for you" does not have the ticket
  When the agent has an open question
  Then the badge is "waiting answer", without a new read of GitHub
```

```gherkin
Scenario: K1-AC10 The work is released
  Given an issue that is closed, or that is "Done" on the board
  When the last step of its agent is 11
  Then the ticket shows "done" and step 20
```

```gherkin
Scenario: K1-AC11 An issue that is open again
  Given an issue in the list of closed issues
  When the last read of the open issues has it
  Then the ticket does not show "done"
```

```gherkin
Scenario: K1-AC12 A sentence about a feature
  Given a ticket without an agent
  And its text or a comment has "a message closes open questions with the words of the owner"
  Then the state is not "waiting answer"
```

```gherkin
Scenario: K1-AC13 A real question in a ticket without an agent
  Given a comment that asks the owner for a decision, and no later comment
  Then the state is "waiting answer"
  When a later comment has the answer
  Then the state is not "waiting answer"
```

```gherkin
Scenario: K1-AC14 An agent that stopped
  Given an active agent that stopped without a question
  Then the badge is not "waiting answer", and the ticket waits for a person
  When it stopped at step 20
  Then the badge is "done", and the ticket waits for nobody
```

## Proof

| Criterion | Level |
|---|---|
| AC1, AC2, AC5, AC8 | Unit, and a run on Atode compared with a manual list of 23 tickets |
| AC3 | Unit: the client has one public function, and a stub server receives only the read query |
| AC4 | Integration with PostgreSQL, and a real restart of the service |
| AC6, AC7 | LiveView test |
| AC9, AC10, AC14 | Unit, a LiveView test, and a look in a real browser (`evidence/k1/NOTES.md`) |
| AC11 | LiveView test |
| AC12, AC13 | Unit |
