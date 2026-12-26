# Evidence for K1, decisions 8 to 14: the state of a ticket (#38)

Date: 2026-12-26. The code of this change, on macOS, with Chromium through Playwright. The server had
its own port, its own database, and one repository that is not real. It had no poller, and no agent
program ran: the runs and the question were rows in that database.

## Before the change

A new test with the sentence "A message closes open questions with the words of the owner." gave
`waiting_answer`, in the text of an issue. The tests for a closed issue, for `Done`, and for an active
agent also failed.

## The ticket page

| Ticket | Badge | Step |
|---|---|---|
| A feature text, no agent | unknown | 6 |
| A comment asks the owner, no agent | waiting answer | 6 |
| The same comment, and an agent works at step 7 | building | 7 |
| An agent with an open question | waiting answer | 6 |
| A closed issue, the agent stopped at step 11 | done | 20 |
| `Done` on the board, the agent stopped at step 11 | done | 20 |
| An agent stopped at step 11 without a question | verifying | 11 |

- **At once.** The ticket page, the Tickets page, and Home were open. When the agent asked a question, the
  badge changed from "building" to "waiting answer", and the ticket came into "Waiting for you" on both
  lists, without a new load of a page. The number on Home changed from 3 to 4.
- **Width.** The closed ticket, the Tickets page, and Home have no horizontal scroll of the page at 375
  and at 1280 pixels, in light and in dark mode.
- No page loaded anything from another server, and the console had no error.

| Picture | What it shows |
|---|---|
| [works-1280-light](works-1280-light.png), [asks-1280-light](asks-1280-light.png) | The same page before and after the question |
| [closed-375-dark](closed-375-dark.png) | A closed issue whose agent stopped at step 11 |
| [tickets-1280-light](tickets-1280-light.png), [tickets-1280-dark](tickets-1280-dark.png) | The list |

## The old and the new rules on real issues

Each issue of two public repositories went through the old and the new rules, as if it was
`In Progress`. Koba wrote nothing.

| Repository | Issues | "waiting answer" before | After |
|---|---|---|---|
| Koba | 38 | 7, all from a requirement in the text | 0 |
| Atode | 135 | 15 | 14 |

The one that changed in Atode was "keep the issue open with the next action and owner", which is not a
question. No other state changed. Some of the 14 are comments that name the owner and ask nothing, such
as "I did not need anything from the owner". They were wrong before, and they still are: see "Limits".

## A defect that the test found

The first version kept the old word in the badge after a question. The page gave the new state the same
name as the saved one, so LiveView compared it with the wrong value. The pages now use another name.

Not tested: the page with a real closed issue, a real agent, and a ticket from Linear.
