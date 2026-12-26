# K21: The question of an agent

Issue: #32. Release: `v0.17.0`. State: built. The owner answered the two questions of the issue on
2026-12-26, and wants no question that Koba can decide by itself.

## Goal

When an agent needs me, I see at once what it asks, what each answer does, and what it recommends. I
answer with one click, and an old question never looks open.

## Sketch

The callout is directly below the title of the ticket, before all other cards.

```text
+= amber border ==============================================+
| (?) Your decision is needed                                 |
|                                                             |
| Which format does the export use?            (large text)   |
| Why now: the tests need one format before the code starts.  |
|                                                             |
| += green border, the whole box is the button ===========+   |
| | CSV  (Recommended)                                    |   |
| | Opens in each spreadsheet.                         -> |   |
| | Why: the users already import CSV files.              |   |
| +=======================================================+   |
| +-------------------------------------------------------+   |
| | JSON                                               -> |   |
| | Keeps the types.                                      |   |
| +-------------------------------------------------------+   |
| +-------------------------------------------------------+   |
| | Both                                               -> |   |
| | Two formats to support. You cannot undo this.         |   |
| +-------------------------------------------------------+   |
|                                                             |
| > Context            (the facts, what waits and continues)  |
| > Other answer                                              |
+=============================================================+

After the answer, in the Agent card:

 (o) The agent works. You have nothing to do.
  v  Which format does the export use?  CSV, 14:32
```

## Decisions

1. **A question is data.** The agent writes a JSON file in its scratch folder and gives it to the
   program `ask` in the folder of its run. Only this program makes a question. Koba never finds one
   in a text.
2. **Limits.** One call has 1 to 4 questions and at most 16 KB. No text has a line break.

   | Part | Rule |
   |---|---|
   | `question` | one sentence, at most 160 characters, ends with `?` |
   | `why_now` | at most 300 characters |
   | `facts` | 1 to 5, each with a `text` of at most 200 characters, and a `file` or an `https` `url` |
   | `answers` | 2 to 4, each with a `name` of at most 60 characters, a `result` of at most 200 characters, and `can_undo`, true or false |
   | `recommended` | `answer` is the name of one answer, with a `reason` of at most 300 characters |
   | `waits`, `continues` | each at most 200 characters |

3. **The question opens when the agent stops its turn.** A headless agent cannot get an answer
   earlier. `continues` says what the agent finishes before it stops.
4. **One question: one click sends the answer.** With more than one question, a click selects an
   answer, and the last click sends all of them in one message. I can change a selected answer
   before that.
5. **An answer is not a permission.** It does not change "May push", and the rules for a push, a
   merge, and a release stay.
6. **A question is only for a real decision:** an action that needs a yes, or a choice that changes
   the result and that the ticket and the repository do not answer. For another choice, the agent
   takes its recommendation and writes it in its report.
7. **The callout is a SaladUI Card, not an Alert.** The Alert of SaladUI always has `role="alert"`,
   so a screen reader would read all of a callout with buttons again and again. Alert stays for
   errors.
8. **Each state has an icon, a name, and one sentence.** Koba uses the data of the run and does not
   read the text of the message.

   | State | When | Sentence |
   |---|---|---|
   | Works | starting or working | The agent works. You have nothing to do. |
   | Decision | an open question, or a question of the terminal | Your decision is needed. |
   | Test | it waits at step 15, without a question | Do the test, and write the result. |
   | Finished its turn ([K23](k23-steps-to-the-end.md)) | it waits at another step, without a question | The agent stopped and asked you nothing. Nothing is necessary. |
   | Done | it waits at step 20, without a question | The agent is done. Read its report. |
   | Failed | the program ended with an error | The agent stopped with an error. Send a message to try again. |
   | Stopped | I stopped it | You stopped the agent. Send a message to continue. |
   | Interrupted | Koba started again | Koba started again, so the program ended. Send a message to continue. |
   | Ended | the session closed | The session of the agent closed. Send a message to continue. |

9. **A file without a web address shows only its path**, with the words "only in the worktree". The
   owner decided this. A file that is the same in the newest commit that the branch shares with the
   default branch of the server gets a link to that commit.
10. **MDEx shows Markdown, without raw HTML.** The owner decided this. The version is fixed, and it
    was older than 7 days.

The next decisions are of the agent that built this. Each one is easy to change.

11. **An HTML tag in a message is visible as text.** Agents write about tags such as `<details>`.
    If Koba removed them, a sentence would lose words without a sign.
12. **Two programs do the same check.** `event.pl` checks where the agent is, so that the agent can
    correct its file. Koba checks again, because an agent can write to the file of the events. The
    limit of 16 KB and "the file exists" are only in `event.pl`: Koba has no file, and the limits of
    the parts already limit the size.
13. **An open question wins over an ended, interrupted, or failed program.** The answer continues
    the conversation, and that is what each of these states needs. The error stays on the page.
14. **When the agent gets no answer, the question opens again.** This is also so when Rex cannot
    open a new session, or the program of a headless agent ends before it reads the message.
    Otherwise my answer would be lost.
15. **A question of the terminal is also in the lists.** It stops the agent in the same way. For it,
    Koba has only its text.
16. **After a new start, Koba keeps the last message of an agent.** Before, it wrote its own text
    over it. The sentence of the state now says what occurred.
17. **Koba waits up to 15 seconds for the end of a headless program before it sends an answer.** The
    program needs a moment after its last word. Without the wait, it would write its old message
    over the new state.

The owner looked at the real page after `v0.17.0`, and wanted a better one. The owner agreed to the
next four decisions on 2026-12-26.

18. **The page says one time that it needs a decision.** The title of the ticket and the card of the
    agent do not repeat it, and the callout does not repeat the step.
19. **The whole box of an answer is the button**, with its name and its result together.
20. **Only an answer that I cannot undo says so.** The same words on each other answer hide it.
21. **What waits and what continues are in "Context"**, because they do not help me to decide.

## Limits

- The tabs and the list of decisions are in another item. It reads `Koba.Work.Questions.of_ticket/2`.
- No answer while the agent still works, and no notification for a question.
- Koba shows no file of a worktree.
- A question of Claude Code about trust or permission stays in the terminal with its keys, inside a
  callout with the same look. Koba never answers it by itself.
- An agent that started before this version does not know `ask`. Its messages stay messages.

## Criteria

```gherkin
Scenario: K21-AC1 The message is formatted
  Given a message with bold text, a list, and code in backticks
  Then the page shows them as formatted text, and the first line has no indent

Scenario: K21-AC2 The message is safe
  Given a message with a script, an HTML tag, an image, and a javascript link
  Then the page has no such element, and loads nothing from another server

Scenario: K21-AC3 The old message goes away
  Given an agent that waits with a message
  When I send an answer, or the agent starts to work again
  Then the message is not on the ticket or in the lists

Scenario: K21-AC4 A complete question
  When an agent calls ask with a complete file and stops
  Then the callout has the question, the answers with their results, and the context
  And the recommended answer is first and has the word Recommended

Scenario: K21-AC5 A part is missing
  When an agent calls ask with a file without a result for an answer
  Then the program names this part, ends with an error, and Koba gets no question

Scenario: K21-AC6 One click
  Given a callout with one question
  When I click an answer
  Then the agent gets the question and this answer in the same conversation
  And the callout is gone, and a line has the question, the answer, and the time

Scenario: K21-AC7 More than one question
  Given a callout with two questions
  When I select an answer for the first one
  Then the agent gets nothing yet
  When I select an answer for the second one
  Then the agent gets one message with both answers

Scenario: K21-AC8 Other answer
  When I write a text in Other answer and send it
  Then the agent gets this text as the answer

Scenario: K21-AC9 A second click
  Given a question that another page already answered
  When I click an answer
  Then the agent gets nothing, and the page says that the question has an answer

Scenario: K21-AC10 The answer does not arrive
  Given a Rex server that does not answer
  When I click an answer
  Then the question stays open, and the page shows the error

Scenario: K21-AC11 A question closes in another way
  Given an open question
  When I answer in the terminal, send a normal message, stop the agent, or start a new agent
  Then the question is closed, and its record says how

Scenario: K21-AC12 A message without the parts
  Given an agent that stops with the text "Which color?" and without a call of ask
  Then the page shows "Message of the agent" and no callout

Scenario: K21-AC13 The states
  Given a run in each state of the table
  Then the page shows the icon, the name, and the sentence of this state

Scenario: K21-AC14 The lists
  Given an open question
  Then the tickets, the Agents page, and Home show the question in one line with a link
  And Home shows it also for a ticket that is in no other list of Home

Scenario: K21-AC15 Another device
  Given a request without the name of a person
  Then the callout has no buttons, and Koba refuses an answer event

Scenario: K21-AC16 Koba starts again
  Given an open question of a headless agent
  When Koba starts again
  Then the question is still open, and my answer continues the conversation
```

## Proof

The tests have the identifiers in their names. `evidence/k21/NOTES.md` has the look in a real browser:
375 pixels without a horizontal scroll, all actions with the keyboard, the focus after an answer, the
names for a screen reader, and light and dark mode. It also has a real turn of a headless agent and
of one on Rex.
