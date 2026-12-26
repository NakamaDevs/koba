# K19: Instructions in the files of a repository

Issue: #29. Release: `v0.15.1`. State: built. The owner decided on 2026-12-26 that a file adds
to the text of Koba, and wins in a conflict.

## Goal

A repository keeps its instructions in `.koba/`, and a part of a monorepo can add its own. An
agent that starts on a ticket gets the step instructions of the repository and of the parts of
the ticket. The Steps page shows where each rule comes from.

## Decisions

1. **Files.** `.koba/spec.md`, `.koba/plan.md`, and `.koba/steps/01.md` to `.koba/steps/20.md` at
   the root are the parent. A part can have the same files, for example
   `apps/web/.koba/steps/07.md`: this is a child. The name of a part is its path, `apps/web`.
2. **Order.** The base text, then the parent, then each child of the ticket. Each file adds to the
   text before it. The prompt says that the later text wins in a conflict, and that a child
   applies only to its part.
3. **Texts in the database stay.** The base text is selected as in [K17](k17-agents.md): the text
   for this repository, then the text for all repositories, then the text of Koba. The page marks
   a text of the database as "only in Koba", so that the owner can copy it to a file and then
   remove it.
4. **Version.** Koba reads the files from the default branch of the server, as the local clone
   knows it. A change that is not pushed and fetched has no effect.
5. **Skip.** A file with only the line `Skip this step.` skips the step for the repository or for
   its part. A later file with other text makes the step active again for its part. When the owner
   sends an agent to a step that is skipped, the order of the owner wins.
6. **Parts of a ticket.** A line `Parts: apps/web, apps/api` in the text of the ticket names them.
   The text of a ticket is data, so Koba uses only names of parts that have a `.koba` folder.
   When it names none of them, the agent gets the list of the parts, and the order to read the
   files of each part that it changes.
7. **A program.** The first line of a step file can name a program for the step, for example
   `Program: mise run verify`. The next line can give it more time, for example `Limit: 120 minutes`. See [K23](k23-steps-to-the-end.md).
8. **A bad file starts nothing.** A file of more than 4,000 bytes gives an error with its path.
   Koba does not cut it, because the end of a rule can be important.

## Limits

- `spec.md` and `plan.md` are for agents that read them, and for the planner since
  [K24](k24-planner-rules.md).
- The page does not write a file and makes no commit.
- Koba ignores a symbolic link, an empty file, another name in `.koba`, and each `.koba` in
  `deps`, `node_modules`, and `.worktrees`.
- Without a clone on this computer, Koba cannot read the files. The page says so, and the agent
  gets the order to read them in its worktree.
- Koba has no limit for all the files together.

## Criteria

```gherkin
Scenario: K19-AC1 No files
  Given a repository without .koba files
  When an agent starts on a ticket
  Then its prompt has the same step instructions as before this change

Scenario: K19-AC2 Parent and child
  Given .koba/steps/07.md and apps/web/.koba/steps/07.md on the default branch
  And a ticket with the line "Parts: apps/web"
  When an agent starts on the ticket
  Then step 7 has the base text, the parent, and the child, in this order, each with its source
  And the prompt says that the later text wins

Scenario: K19-AC3 Another part
  Given a child in apps/api that the ticket does not name
  When the agent starts
  Then the prompt does not have the text of apps/api

Scenario: K19-AC4 A ticket without parts
  Given a repository with children, and a ticket without a "Parts:" line
  When the agent starts
  Then it gets the parent, the list of the parts, and the order to read the files of each part
  that it changes

Scenario: K19-AC5 An unknown part
  Given a ticket with the line "Parts: ../other, no/such"
  When the agent starts
  Then Koba reads no file for these names

Scenario: K19-AC6 Send an agent to a step
  Given an agent that started with the part apps/web
  When the owner sends it to step 7
  Then the message has the parent and the child of step 7

Scenario: K19-AC7 A text in the database
  Given a saved text for step 7 of this repository, and .koba/steps/07.md
  When an agent starts
  Then it gets the saved text and then the file
  And the saved text is still in the database

Scenario: K19-AC8 Skip a step
  Given .koba/steps/18.md with only "Skip this step."
  When an agent starts
  Then its prompt says to skip step 18

Scenario: K19-AC9 A file that Koba cannot use
  Given a step file of more than 4,000 bytes
  When the owner starts an agent
  Then no agent starts, and the error names the file and the limit

Scenario: K19-AC10 The Steps page
  When the owner selects a repository
  Then each step shows its base text with its source, and each file with its path and its text

Scenario: K19-AC11 An agent outside Koba
  When an agent reads AGENTS.md of Koba
  Then one line points to .koba/spec.md, .koba/plan.md, and .koba/steps/, and to the same files
  in a part
```

## Proof

The tests have the identifiers in their names. `evidence/k19/NOTES.md` has the look at the page in
a browser.
