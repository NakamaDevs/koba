# K24: The planner uses the spec and plan files of a repository

Issue: #30. Release: not released. State: built. The owner accepted the decisions 1 to 5 in the
issue on 2026-12-26.

## Goal

The planner ([K18](k18-planner.md)) writes each draft with the spec and plan rules of the repository
and of the parts that the draft touches. The owner sees these parts and can correct them before the
draft becomes a ticket. The files are the ones of [K19](k19-instruction-files.md).

## Decisions

1. **One run of the model.** The model gets the rules of the parent and of all children, each with
   its path. It names the parts of each draft, and uses only the rules of these parts and of the
   parent.
2. **Order.** The defaults of Koba, then the parent, then the child. The later rule wins in a
   conflict.
3. **Limits of a rule.** A rule changes how a spec or a plan is written. It cannot change the form
   of the answer, the tools, or the safety rules of the planner.
4. **A correction of the parts** is saved at once, but starts no model, because a run costs money.
   The draft says that its text is for other parts, and gives a button to write the drafts again.
   The owner can also add the draft as it is.
5. **The ticket** gets the line `Parts: apps/web, apps/api`, so that an agent gets the step
   instructions of these parts.

### Small decisions

6. **A draft keeps the parts that its text is for,** in `written_for`. The issue planned a mark
   `parts_changed`. With the mark, a draft that gets its first parts back would still say that its
   text is for other parts.
7. **A part is each folder with a file that K19 knows,** also when it has only step files. An agent
   needs its name in the ticket.
8. **The rules together have a limit of 60,000 bytes.** They are an argument of a program, and a long
   text costs money in each run. An error is better than a cut, as in K19.
9. **The button writes all drafts of the plan again,** because a run for one draft is not included.
   The text at the button says so. Texts that the owner changed go to the model as earlier drafts.
10. **The line comes only from the selected parts.** When a draft has or had parts, Koba removes
    another `Parts:` line from its text. If not, the ticket could name a part that the owner removed.
    The names are in alphabetical order, as on the page.
11. **The page reads the names of the parts one time.** Load the page again to see a new part. A
    part that a draft has and that does not exist now stays, until the owner removes it.
12. **Without files, the instructions for the model are the same text as before.**

## Limits

- Koba reads the files from the default branch of the server, as the clone knows it (K19). When the
  clone has no such branch, the planner uses the defaults. The Steps page says why.
- A step file that is too long also stops the planner, because K19 reads all files together.
- Not included: a form that changes the files, a run for only one draft, and a change of the parts
  after the draft is a ticket. The owner changes the line in the tracker.

## Criteria

```gherkin
Scenario: K24-AC1 No files
  Given a repository without .koba files
  When the owner writes an idea
  Then the planner uses the same rules as before this change, and a draft shows no parts

Scenario: K24-AC2 Rules of the parent and of a child
  Given .koba/spec.md and apps/web/.koba/plan.md on the default branch
  When the owner writes an idea
  Then the model gets the defaults, the parent, and the child, in this order, with their paths

Scenario: K24-AC3 The parts of a draft
  Given an answer of the model with the part apps/web for a draft
  Then the draft shows apps/web as selected, and the other parts as not selected

Scenario: K24-AC4 An unknown part
  Given an answer with a part that has no .koba folder
  Then the draft does not have this part

Scenario: K24-AC5 Correct the parts
  Given a draft with the part apps/web
  When the owner selects apps/api in its place
  Then the draft keeps apps/api after a new load of the page
  And it says that its text is for other parts, and no model started
  When the owner selects only apps/web again
  Then the message goes away

Scenario: K24-AC6 Write again
  Given a draft with corrected parts
  When the owner presses the button to write the drafts again
  Then the model gets the corrected parts and the order to keep them
  And the new drafts do not have the message about other parts

Scenario: K24-AC7 The ticket
  Given a draft with the parts apps/web and apps/api
  When the owner adds it to a tracker
  Then the text of the ticket has one line "Parts: apps/api, apps/web"

Scenario: K24-AC8 A file that Koba cannot use
  Given a spec file that is too long, or rules that are too long together
  When the owner writes an idea, or asks for a change
  Then no model starts, and the error names the file or the limit

Scenario: K24-AC9 The Steps page
  When the owner selects a repository with spec and plan files
  Then the page shows the text and the path of each file
```

## Proof

The tests have the identifiers in their names. `evidence/k24/NOTES.md` has the look at the pages in
a browser, and one real run of the model.
