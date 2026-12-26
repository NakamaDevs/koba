# K20: Plans and reports in a Rex session

Issue: #31. Release: `v0.16.0`. State: built. The owner decided on 2026-12-26 that a session closes
when its run ends, also after an error.

## Goal

When the default place is Rex, I can watch each model that Koba starts for a plan
([K18](k18-planner.md)) or a report ([K12](k12-tasks.md)) in the Rex app of this computer. Koba gets
the same answer, cost, time limit, and queue as before, and the model gets no new rights.

## Decisions

1. **The default place on the Agents page decides.** There is no new setting. Koba reads it when the
   model starts, so a change does not touch a model that works.
2. **These sessions are always on this computer**, also when the default Rex server is another one.
   Only this computer has the clone and the data.
3. **The model still runs with `claude --print`.** Only its output format changes, to a stream. A
   small program in the session shows the stream as text: what the model writes, and the name and the
   target of each tool. It does not show the result of a tool. It is not a chat: text that I type
   does not go to the model.
4. **The model gets the same short list of variables** as headless. The shell of the owner has keys,
   and the program in the session removes them. The path of the programs comes from this shell.
5. **When Rex cannot open a session, the run fails** with the reason. Koba does not start a hidden
   model in its place.
6. **The session closes when the run ends**, also after an error or a stop. The plan or the report has
   the reason of an error. When the owner opened another terminal in the session, only the terminal
   of the model closes.
7. **A folder below `~/.koba/models/` holds the run.** Only the user can read it. It has the request
   and the answer, and it goes away with the session. The model ends when this folder or Koba is
   gone.
8. **The next start of Koba closes what stayed.** The name of the folder says which process of Koba
   made it. Koba does not touch the folder of a process that still works, because two servers of
   Koba can use the same computer.

## Limits

- The agents of tickets ([K17](k17-agents.md)) and the checks of a review do not change.
- With a schema, the model gives its drafts through a tool. The terminal shows the name of this
  tool, and the drafts are on the page.
- When Rex does not answer at the end of a run, the model still ends, but its empty session stays
  until the next start of Koba.
- When Koba ends while Rex makes a session, or Rex answers too late, the model ends, but Koba does
  not know the session. The owner closes it.
- After I close a session, Koba needs up to 15 seconds to see it.

## Criteria

```gherkin
Scenario: K20-AC1 A plan in Rex
  Given the default place is Rex
  When I start or revise a plan for example/koba
  Then Rex on this computer gets a session with the name "plan-koba"
  And the plan gets its drafts, its summary, and its cost

Scenario: K20-AC2 A report in Rex
  Given the default place is Rex
  When a review, or its report step by hand, writes the report of the project "Atode"
  Then Rex gets a session with the name "review-atode"
  And Koba has the report, and the trace has the tokens and the cost

Scenario: K20-AC3 See the work
  Given a model that works in a session
  Then the terminal shows its text and the name and target of each tool before the run ends
  And it does not show the content of a file that a tool read
  And control characters from the model do not reach the terminal

Scenario: K20-AC4 The same limits
  When the model starts in Rex
  Then its tools, closed files, safe mode, system prompt, and schema are the same as headless
  And it gets only the permitted variables, and not the other variables of my shell

Scenario: K20-AC5 The time limit
  When a plan passes 15 minutes, or a report passes 5 minutes
  Then the program and its children end, and Koba shows the same time limit error as headless

Scenario: K20-AC6 The queue
  Given that all places of the queue "model" are in use
  When another plan or report is due
  Then it has no session until a place is free

Scenario: K20-AC7 The end of a run
  When a run succeeds, fails, passes its limit, or is stopped in Koba
  Then its program ends, its session closes, and its temporary files go away
  And a session in which I opened another terminal keeps that terminal

Scenario: K20-AC8 I close the session
  When I close the session while the model works
  Then the program ends, and the plan or the report says that the session closed

Scenario: K20-AC9 Koba ends
  Given a model that works in a session
  When Koba ends
  Then the model ends too
  And the next start of Koba closes the session that stayed, and no session of a Koba that works

Scenario: K20-AC10 Rex does not answer
  Given the default place is Rex, and Rex cannot make a session
  Then the plan or the report fails with the reason, and no hidden model starts

Scenario: K20-AC11 Another default server
  Given the default place is Rex on the server "mini"
  When a plan starts
  Then its session is on this computer

Scenario: K20-AC12 Headless
  Given the default place is Headless
  When a plan or a report starts
  Then no Rex session exists, and the result is the same as before
```

## Proof

The tests have the identifiers in their names. `evidence/k20/NOTES.md` has a real plan in a real Rex
session.
