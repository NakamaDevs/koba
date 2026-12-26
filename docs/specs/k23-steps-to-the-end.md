# K23: Each step as a program or a small session

Issue: #33. Release: v0.22.0. State: on `main`, before its first real ticket. On 2026-12-26 the owner asked for steps 1 to 20 without
an action of the owner. Only something that the spec does not answer may stop the work.

## Goal

A ticket has one Rex session, with one tab for each step that starts. A step is a program or a new, small Claude session. Koba takes the ticket from start to release without a question when the evidence is complete. Headless works the same way, without tabs.

## Decisions

### Runs, tabs, and context

1. **Run and attempt.** A run stays the work on one ticket. It has step attempts. Each attempt has its own ID, kind (program, Claude, or owner), state, events, cost, handoff, and proof. A Claude attempt has its own conversation.
2. **Names.** The session has the name of the ticket and keeps it. A tab has the number and name of the step, for example `07 Tests and code`. Later attempts are `07 Tests and code (2)`, and a correction is `09 Local checks, fix 1`. Koba finds sessions and tabs by ID, not by name. A rule refuses `rex` commands of the agent.
3. **Context.** A Claude step gets the ticket, the general rules, the instructions of this step only (K19), and the handoff parts from the table below. Step 1 saves the text and the last comments of the ticket in the folder of the run. The comments go only to steps 2 and 3. Ticket text and handoffs are data, not orders.
4. **Handoff.** Each step ends with a JSON file of at most 6,000 bytes: result, summary (at most 400 bytes), decisions, files, evidence, and questions. A small program checks and saves it, so that the agent can correct an error at once. Koba checks it again. When it is missing or wrong at the end, Koba asks for it one time.
5. **Results.** `done`, `nothing_to_do`, `changes_needed` (only step 10), and `failed`. A question is a part of the handoff, and does not always stop the run.

### Who does a step

| Kind | Steps |
|---|---|
| Program only | 6, 9, 12, 13, 14, 17 |
| Program first, Claude when the program cannot do it | 1, 8, 16, 19, 20 |
| Claude | 2, 3, 5, 7, 10, 11 |
| The owner, only when necessary | 4, 15, 18 |

6. **Own programs.** The first line of a step file can name a program, for example `Program: mise run verify` in `.koba/steps/09.md`. The other lines stay the instructions for Claude. The program of the root runs first, and then the program of each part of the ticket, in its folder. Koba reads the line from the default branch, so a change in the worktree cannot replace it.
7. **Input and output of a program.** It runs in the worktree. It gets the path of a JSON file with the ticket, the commit, and the handoff parts. Status 0 is `done`. It can write its own handoff. If it does not, Koba makes one from the status, the commit, and the last lines.
8. **Programs of Koba.** These are used when the repository names none:

| Step | What the program of Koba does |
|---|---|
| 1 | Saves the ticket. Gives it to Claude only when it has no text, or when another open ticket has almost the same title |
| 6 | Fetches, and puts the branch on the newest base |
| 8 | Commits the files that the handoffs name, with the ticket number in the body. A changed file that no handoff names goes to Claude |
| 9 | Runs the `checks` of K13 in the worktree |
| 12 | `koba:pull-request` (the default) pushes the branch, opens a pull request, and merges it when GitHub permits it. A repository can select `koba:push-main` |
| 13 | Waits until the main branch of the server has the work |
| 14 | Reads the automated tests of exactly the commit on main. When the repository has none, it runs the checks on this commit in a clean copy |
| 16 | `koba:release` pushes the version commit and the tag, and makes the release. Without a program, Claude prepares the version and the notes. Without a program and without a text for this step, it is "not needed" |
| 17 | Has no default. Without a program, the step is "not needed" |
| 19 | Has no default. Claude looks at the real system, and only reads |
| 20 | Makes the report from the handoffs, and saves it in Koba |

9. **A failed program.** Koba starts a small Claude session. It gets the name of the program, its status, the last lines, the changed files, and the instructions of this step. It corrects the cause and does not run the action itself. Then the program runs again. The limit is 3 corrections for each step.
10. **Owner steps.** Step 4 is necessary only when there is a question. Step 15 is necessary only when the owner wants to test a criterion that no program can prove. Step 18 is necessary only when the repository has a text for it. In all other cases they are "not needed", without a tab.

### Decisions and questions

11. **The agent decides.** It writes each decision with its reason, the other options, and its evidence. Koba saves them all, and the agent card lists them by step.
12. **Reasons for a question.** There are only four:
    - a release to production when evidence is missing and the agent cannot make it;
    - an action that destroys data that the ticket did not make, without a backup or a way back;
    - a cost or a public message outside the ticket;
    - a choice about the product that the spec does not answer and that is hard to change later.

    The handoff program refuses a question without one of these reasons, a recommendation, and the first step that needs the answer. Koba itself can also ask when a limit is reached.
13. **No question** is necessary for an action that Koba can undo, or that touches only the worktree, tabs, test databases, and branches of the ticket.
14. **One message.** A ticket has one open message with all its questions. A new question goes into the same message. Koba goes on with each step that does not need an answer, and waits only before the first step that needs one. The owner can accept all recommendations with one button. An answer becomes a decision of step 4.

### Evidence gives the permission

15. **The check.** Before a push, a merge, a release, and a deployment, a program of Koba checks four conditions:
    - each criterion of step 3 has evidence: a test that exists in this commit and has the ID of the criterion, or a command that Koba runs again with status 0, or a result of the owner. The word of a model is not evidence;
    - all checks passed on exactly this commit, with no changed file before or after them;
    - the last review is for this change, and has no open finding;
    - each changed file is in the plan, or in a written decision of step 7, 9, or 11. The branch has no commit of another ticket.
16. **All true:** Koba goes on without a question. It saves the proof: the action, the commit, each condition with its evidence, and the time.
17. **One is missing:** Koba sends the work back to the step that can correct it: step 7 for a criterion, step 9 for the checks, step 10 for a missing review, and step 11 for an open finding or a file outside the ticket. After 2 returns for the same reason, Koba asks the owner. The yes of the owner is for one action and one commit.
18. **Only the program acts.** A Claude session of a step can never push, merge, release, or deploy. The same program checks the evidence and then does the action, so that nothing can change between them.
19. **A new commit needs new checks.** The review stays valid only when the content of the change is the same, for example after a move to a new base, or when only the version files of the release program changed.
20. **Data.** The review must say if the change destroys data, and what the way back is. A migration that removes data, without a way back in the review, always becomes a question.
21. **Rules of a repository stay.** Koba never uses a force push or the right of an administrator to go around a branch protection. It shows "waits for another person", and goes on when GitHub permits the merge. A review of a person that asks for changes goes to step 11.
22. **May push goes away** for new runs. This changes decision 8 of K17.

### From step to step

23. **Review and corrections.** Findings in step 10 start step 11, then 8, 9, and 10 again. After 3 reviews with findings, Koba asks the owner.
24. **Limit for all.** Koba starts at most 40 attempts in one run by itself. Then it asks the owner.
25. **Go back.** The owner can start an earlier step again, with a message. The later attempts stay readable, but Koba does not use their handoffs and proofs.
26. **Talk.** The owner can continue the conversation of an earlier Claude step with `claude --resume ID`. This does not start another step. (Changed by 109.)
27. **Old agents.** A run from before the update keeps its one conversation, its May push, and its rules until it ends.

### What each step gets from earlier steps

"All" is the full handoff without the reasons and the other options of the decisions. A missing or skipped source is named as missing. Only the newest valid attempt counts.

| Step | Parts from earlier steps |
|---|---|
| 1 Backlog | Nothing |
| 2 Triage | 1: all, and the saved ticket |
| 3 Requirements and spec | 1: summary. 2: all |
| 4 Questions | The questions of all steps until now |
| 5 Plan | 2: files, evidence. 3: all. 4: decisions |
| 6 Started | Nothing. Koba gives the folder and the branch |
| 7 Tests and code | 2: evidence. 3: criteria, decisions, files. 4: decisions. 5: all. 6: summary. After a return: the missing condition |
| 8 Committed on a branch | 3, 5, 7, and 11: files. 7 or 11: summary |
| 9 Local checks | 8: commit |
| 10 Review | 3: criteria, decisions, files. 4: decisions. 5: files. 7 and 11: evidence, files outside the plan. 8: commit. 9: evidence. In a new review also 10: findings |
| 11 Corrections | 3: criteria. 4: decisions. 5: files. 9: evidence. 10: findings |
| 12 Push to main | For the check: 3: criteria. 5: files. 7, 9, and 11: evidence, decisions about files. 8: commit. 10: findings, data |
| 13 On main | 12: commit, pull request |
| 14 Automated tests | 13: commit on main |
| 15 Test by a person | 3: criteria without evidence. 7: summary. 14: summary |
| 16 Release | The parts of step 12. 7: summary. 14: evidence. 15: result |
| 17 Deploy | 14: evidence. 16: commit, version, proof |
| 18 Store approval | 16: version. 17: summary |
| 19 Acceptance on the real system | 3: criteria. 16: version. 17: evidence. 18: summary |
| 20 Published and reported | The summary and the open questions of each step. 12, 16, and 17: proof. 19: evidence |

Step 10 does not get the explanations of step 7, so that the review is independent.

### Added on 2026-12-26

The owner saw these two defects in a real run.

28. **`gh release list` and `gh release view` never ask the owner.** They only read, but the rule
    named each command that starts with `gh release`. The rule now names only the ones that change a
    release: `create`, `new`, `edit`, `delete`, `delete-asset`, and `upload`. It also names a
    release command that starts with an option, because Koba cannot see its action there. A hook that
    says yes is not a way, because Koba never answers a question about permission by itself.
    `gh pr merge --help` still asks, because a rule cannot permit only the help.
29. **"Your turn" shows only when the owner must do something.** That is an open question, a question
    of the terminal, a test of step 15, or an error. An agent that stopped without a question has
    the state "Finished its turn", and the page says that nothing is necessary.
30. **A release has all commits on main, also those of other tickets.** Koba releases them without a
    question when the checks passed on exactly this commit. The proof lists the other commits. This
    was the open question of the issue, and Koba uses its recommendation.
31. **A command counts as evidence only when it is a `mise` task of the repository.** A model writes
    this command, and the program that checks it has more rights than the model. So it runs without
    a shell, and a task with deploy, release, publish, push, or merge in its name never runs.
32. **The review has one digest for each file.** The patch ID of Git is for the whole change, so it
    cannot leave out the version files of a release. The digest also stays the same on a new base.
33. **The agent saves its handoff with the program that also takes its questions,** `event.pl`, and
    not with a second one. The check of a question is then in one place. (Changed by 103: the hook does it.)
34. **Claude Code does not change the name of a tab.** It writes a title to the terminal by itself.
    Koba starts each Claude step with `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1`, which turns this off.
35. **One program runs all others:** `priv/work/program.pl`. It has the programs of Koba for steps 1,
    6, 8, 9, 13, 14, and 20, with the names `koba:ticket`, `koba:base`, `koba:commit`, `koba:checks`,
    `koba:main`, `koba:tests`, and `koba:report`. It is in Perl and not in shell, because it writes
    JSON. A repository can name one of them too. Only steps 12, 16, and 17
    can start `koba:push-main`, `koba:pull-request`, or `koba:release`, and always through `gate.pl` (53).
36. **A program gets its files in the environment,** and not as an argument, because
    `mise run verify FILE` would give the file to the task. `KOBA_INPUT` is the input,
    `KOBA_HANDOFF` is its own handoff, and `KOBA_REPORT` is a longer text for the owner. The next
    program starts only after status 0.
37. **The status of a program decides,** and not its handoff. 0 is done. 10 waits for another person
    or a check. 12 needs the newest base. 20 gives the step to Claude: the attempt is "handed over",
    and Claude does this step without a new start of the program. Each other status is a failure,
    and starts a correction. A program with a wrong handoff also failed.
38. **Step 6 uses a rebase, or a merge when the server has the branch.** After a rebase, only a force
    push could update this branch, and Koba never uses one. Changes without a commit stay. After a
    conflict, the branch is as before, and Claude corrects it.
39. **Step 8 makes one commit for each round.** The type comes from the name of the branch, and the
    text from the summary of step 11 or 7. It says `Refs`, because `Fixes` would close the ticket
    before the release.
40. **Step 9 runs all checks, also after a failure,** so that one correction gets all failures. Only a
    failure of `checks:setup` stops it.
41. **Step 14 looks 6 times for tests before it says that the server has none,** when the commit has a
    workflow of GitHub. A server needs some time to show them. An error of GitHub is a failure, and
    not "no tests". When there are none, the checks run in a clone in the folder of the attempt, and
    Koba removes it after them.
42. **Two titles are almost the same when they share 4 of 5 words.**
43. **Each Claude attempt has its own folder,** `~/.koba/runs/RUN/ATTEMPT/`, with its settings,
    its schema, and its events. The file `ticket.md` is in the folder of the run. Only
    steps 1 to 3 get its path. The later steps have the criteria, and the number of the ticket.
44. **A hook also refuses the actions,** because a rule sees only the start of a command. It finds
    `git -C app push`, `sh -c "git push"`, and the tools of an MCP server that push or merge. It
    can also refuse a command that only has these words in a text. A script in a file is not
    visible to it, as the limits below say.
45. **The refused programs are the ones of steps 12, 16, and 17** of the repository and of all its
    parts, also when the ticket does not name the part. In the same way, `gh workflow run` and a
    `gh api` call that writes are not permitted, because they can deploy or merge.
46. **No question stays in the terminal of a step.** Koba refuses each question of Claude Code about
    permission. The question about the trust in the repository is not one of these, and stays for the owner (108).
47. **A Claude step does not commit.** Its handoff names its files, and step 8 commits them. Only a
    correction of a program and steps 6, 8, and 16 commit, because no step 8 comes directly after
    them.
48. **A file outside the plan needs a decision that has its path in `evidence`.** So Koba can find
    the file without a guess.
49. **The words of the owner at the start go to each Claude step.** Koba keeps them in the field
    `prompt` of the run. An old run has its first message there.
50. **The missing condition stays in the prompt until the step ends well.** A session that broke did
    not answer it.
51. **`Work.start` gets `"mode" => "steps"` for a run with steps.** Without it, a run is a single
    session as before. The form of the pages sends this value only when the pages can show the steps.
52. **The run shows its current attempt.** Session, tab, state, step, message, and the sum of the cost
    are also in the run, so the pages work as before.
53. **`program.pl` starts `gate.pl` for steps 12, 16, and 17,** also for a program of the repository.
54. **The next step starts one time.** A lock on the run and unique positions of the attempts prevent a
    second start, also when a hook, the clock, and a new start of Koba come together.
55. **A program that waits (status 10) stays in its tab** and looks again each 5 minutes. Only the
    first wait gives a message.
56. **The base of the ticket is the base of its first good step 12.** After a push, `main` already has the
    work, and the check must still see all of it. Limit: after a new base, commits of other people can
    look like files outside the plan, and then Koba asks.
57. **A new commit needs no new review when the change is the same.** Steps 9 and 10 save a digest of each
    changed file. The files of a version do not count: `CHANGELOG`, `VERSION`, and the known files of
    packages. A review with a finding is never valid for a later commit.
58. **A change without a commit at the check goes back to step 8,** and not to step 9.
59. **`koba:release` takes the version and the notes from the first numbered part of `CHANGELOG.md`.** When
    the part does not exist, when `Unreleased` has lines, or when the tag exists with other content,
    Claude prepares the version. Then the program starts again. After 3 times Koba asks.
60. **The tag goes on the commit of `main`** when a merge on the server made a commit with the same files.
61. **After a correction of step 14 the ticket goes to step 9,** because the new commit needs its checks.
62. **Step 4 never starts.** Its decisions are the answers of the owner. Each answer counts at once, and a
    question stops only the step in `needed_step`.
63. **Steps 15 and 18 are questions with Yes and No,** and only when a criterion has `owner: true`. No
    goes back to step 7. The missing answer does not stop step 12, but it stops steps 16 and 17.
64. **Koba asks with the same questions as an agent.** The answers are "Go on", "Do it", "Try again", and
    "Stop". "Do it" is only for this action and this commit. An answer sets the counts of the limits to
    zero. Other words go to the next Claude step.
65. **A closed tab stops the run,** because a person closed it. A program that ended without a result is a
    failure of its step. Koba asks a session one time for a handoff that is missing.
66. **An error of Rex, or instructions that Koba cannot read, stop the run with the text.** With an unread
    file, Koba could use a wrong program for the push.
67. **After a new start of Koba, tabs go on.** Koba finds a tab that it did not save by its name. A headless
    session continues its conversation, and a headless program starts again. An action first looks if it
    is already done.
68. **At the end the run waits, with the report as its message.** The tabs stay open.
69. **Step 1 reads the ticket from the tracker,** because the store of Koba has no text of it. When this
    fails, the prompts tell the later steps to read it. The text and the comments have a limit of 30,000
    bytes each.
70. **A step does not need Koba to be on.** `event.pl` ignores a closed connection. Without this, step 9
    broke in a real tab when Koba was off, and each hook gave an error.

### The pages, added on 2026-12-26

71. **Each new agent of the pages is a run with steps.** The form has no "May push", and starts at step 1,
    also when Git shows a later step, because the later steps need what the earlier ones found. The
    owner can select another step.
72. **The ticket page answers three questions, in this order:** if Koba needs an answer, which step works,
    and what each step did and decided. Each step shows its summary and at most 3 decisions. The
    reasons, the other options, the evidence, the proof, and the tries are one click away. The later
    steps are one line.
73. **A question that does not stop the work yet has another title.** The page says "Koba has a question",
    and before which step Koba waits. The badge stays "works", and Home and "Waiting for you" show the
    question only when Koba waits for it.
74. **Each answer counts at once,** and not only with the last one, as it does for an agent with one
    conversation. With two or more questions, one button accepts all recommendations.
75. **At the end the run stays the agent of the ticket.** So the ticket shows "done" at step 20, as decision
    8 of [K1](k1-observe.md) says, also when the issue is still open. "Close this agent" ends it. This
    corrects the first code, which ended the run and lost the state.
76. **In a run with steps, the step of Koba is the step of the ticket,** also when Git shows a later one.
    Koba can go back, and the word of an old agent counts only when it is further. The other card with
    20 steps is then not on the page. It comes back for a closed ticket.
77. **"Go on" is one button** after an error, a stop, or a closed tab. "Start this step again" is behind a
    click, because it drops the later results.
78. **The step files of Koba name their programs:** `mise run verify`, `koba:push-main`, and
    `koba:release`. The text about `mix precommit` and the browser is now in `.koba/steps/07.md`,
    because step 9 has no Claude session when all is good. An agent with one conversation gets
    words in place of the `koba:` names, with the yes of the owner, because it has no such program.

### After the review of the release, added on 2026-12-26

79. **The route of the repository decides if Koba merges alone.** Koba reads `mode` in
    `.nakama/delivery.json` from the default branch of the server, directly before the merge. Only `solo`
    and `agent` merge without an approval. Another value, a broken file, or no file needs one.
80. **An approval is a review with "approve" on exactly this commit,** from an owner, a member, or a
    collaborator who did not later ask for changes. `reviewDecision` alone is not sufficient: GitHub leaves
    it empty when its own rules ask for 0 approvals, and it does not name the commit. Koba also stops when
    it has a value that is not `APPROVED`. A new commit needs a new approval.
81. **A repository without the file can permit the merge** with this first line in `.koba/steps/12.md`:
    `Program: koba:pull-request without-approval`. The file `.nakama/delivery.json` is stronger than this word.
82. **`koba:push-main` and the push of `koba:release` stop with status 13** when the file asks for an
    approval, or when it is broken. Without the file they work, because the repository names them itself.

83. **A watch looks at each open attempt, on Rex and headless.** It counts the seconds without a new
    line, and the seconds of work. One look counts at most one minute, so the sleep of the computer and a
    stop of Koba are not work. The time in the queue of the headless agents does not count.
84. **The limits:** 15 minutes for a Claude session without a new line and without an open tool, 60 minutes
    for one tool or one program without a new line, and 4 hours for one attempt. The call that waits for a
    subagent is not an open tool, because the subagent writes its own lines.
85. **A repository can give its programs more time** with a second line in the step file, for example
    `Limit: 120 minutes`, from 1 to 1440. A value below 60 changes nothing. With more than one program in a
    step, the longest value counts for each one. The attempt has 4 hours, or this value when it is longer.
86. **After a limit, Koba ends only the program of this attempt, and then the attempt.** On this computer it
    ends the process and its children. On another computer it presses `ctrl+c` three times, and closes the tab
    only when this does not help. The next attempt starts after the old program ended, because both use
    the same worktree. When Koba cannot end it, the run stops with this text.
87. **The step then starts one more time, and after that Koba asks.** Claude does not correct a program that
    does not end, because it has no error to correct.
88. **A program that waits for a person (status 10) is not stuck.** It writes a hidden line at each new look, so
    Koba still sees a look that hangs. After 24 hours the page says it, and the owner gets one
    notification with only the repository, the number, and the step.
89. **The hook `StopFailure` says why Claude Code ended a turn.** Koba tested this with 2.1.358 in a terminal and
    headless, against a false API. `rate_limit` waits for the time in the text of Claude Code ("resets 3:45pm"),
    because no hook gives it as a number. Without a time, Koba tries again after 30 minutes. `server_error` and
    `unknown` try again after 5 minutes. The same conversation goes on, and no try is lost.
90. **After 12 such errors without work between them the attempt fails.** So an overload also has an end.
91. **An error of the account stops the run,** and not the step: the sign-in, a payment, or a model that does not
    exist. For the sign-in the text says `claude auth login`. "Go on" starts the step again.
92. **A background command keeps the turn open.** The hook `Stop` names the commands and timers that still work, and
    Claude Code starts the next turn when they end. Until then no handoff is missing. The limit is the one of a
    tool. Headless, Claude Code itself waits for them, now also for 60 minutes and not for 10.
93. **A long push keeps its connection.** A `pre-push` hook can work longer than a silent SSH connection
    lives, so Koba pushes with `ssh -o ServerAliveInterval=30`. When the owner configured an SSH command
    (`GIT_SSH_COMMAND`, `GIT_SSH`, or `core.sshCommand`), Koba does not change it.
94. **After an error of a push, the server decides.** This is true for a push to the main branch, to the
    branch of a pull request, and for a tag. When the server has exactly this commit, the push is done.
95. **Status 13 means that a rule forbids the action.** No session of Claude can help, so Koba starts no
    correction and asks at once, with the last line of the program as the reason. "Go on" starts the step
    again, after the owner changed the rule or the program. No answer goes around the rule. A program of a
    repository can also end with 13. Koba uses it for a route that asks for an approval, for a server that
    refuses a push by a rule or a hook, and for a `koba:` name that is wrong. This corrects decision 82,
    which had status 1 before.
96. **When Rex does not answer, Koba waits and asks again.** This time does not count for the limits,
    because Koba does not know what the program does. After 5 minutes the page says "Rex does not answer". A
    missing handoff also waits until Rex is back. Only a new tab that Rex cannot open stops the run, with
    the text of Rex, because then no program works. "Go on" tries it again.
97. **One notification for each stop:** when Koba or the terminal needs an answer, when the run stopped with
    an error, and when all steps are done. An answer to one of two questions is not a new stop. When the
    owner stops the agent or closes its tab, there is no notification.
98. **A notification has only the repository, the number, and the step,** and never words of the ticket.
99. **`KOBA_NOTIFICATIONS=off` turns all notifications of Koba off,** also those about the tasks. It is a
    setting of one computer, as the other `KOBA_` ones, and not a part of `koba.json`.
100. **A repository without checks is visible at the start.** The form and the page say that Koba stops at step
    12 and asks, and how to prevent this. It is true when step 9 has no program of the repository, and Koba
    knows no task `checks` there. Koba looks again before each step, because the owner can add checks.

### Structured steps, added on 2026-12-26

A test with real sessions of the smallest model (Claude Code 2.1.358, 0.08 dollars) came first. The results are in
`evidence/k23/NOTES.md`. The refusals of `event.pl` work in this mode, so it is safe.

101. **Each Claude step runs with `claude --print --output-format stream-json --json-schema`,** on Rex and headless.
    `claude.pl` starts it, reads its events, prints readable text, and tells Koba the result. On Rex it works in the
    tab of the step. Koba does not use `--bare`, because it has no hooks and no sign-in of the subscription.
102. **One schema for each step, from one source:** `Koba.Work.Schema`. Its descriptions tell the agent what the later
    steps need, so the prompt has no example of the JSON. Step 3 must give `criteria`, step 10 `findings` and `data`,
    and steps 5, 7, 11, 16, and a correction must give `files`. Other documents point to this module, and copy nothing.
103. **The structured output is the handoff.** The program `handoff` of a session is gone. A schema cannot say all rules,
    for example "exactly one of test and command". So a hook checks the output before Claude Code takes it. It
    refuses a wrong one with the name of each wrong part, and the agent corrects it at once. Koba checks it again.
104. **Only the result of the program ends a turn.** Claude Code calls the hook `Stop` also before the structured output, and
    then it asks the agent for this output. So `Stop` says nothing about the end of a step. `claude.pl` writes one line
    `result`, after its Claude ended, because the next step uses the same worktree.
105. **`is_error` and a missing output are two different things.** A session that never gives a correct output ends with
    status 0 and without `is_error`. Then Koba asks one time, in the same conversation. An error has a name in the
    stream: Koba waits after a limit or an overload (89), stops after an error of the account (91), and each other
    error is a failure of the step. A Claude that ended without a result is also a failure.
106. **The reset time of a limit is a number in `rate_limit_event`.** Koba uses it when the event says `rejected`, and reads
    the text of Claude Code only when there is no number. No test saw a real limit.
107. **On Rex, `claude.pl` waits for the next message after a turn without a handoff.** Koba writes it there with the keys of
    Rex, as before, so this also works on another computer. A text that a person typed during the turn is dropped,
    because it could mix with the message of Koba. After a handoff, or an error that no message can correct, it ends.
108. **Koba looks if the owner trusts the repository.** With `--print`, Claude Code does not ask, and works also in a folder
    without trust. But the files of a repository can run code, and only the owner may trust them. So `claude.pl` looks in
    `.claude.json` of Claude Code for the worktree, the clone, and the folders above them. Without trust, or when it
    cannot read this file, no session starts, and the run stops with the command that the owner must run one time. This is
    true on Rex and headless.
109. **The owner cannot write into a step that works.** "Write to Koba" gives the text to the next step, or says that the
    agent works now. The tab and the page show `claude --resume ID` for the conversation after the step.
110. **The page shows the same events live:** each text of Claude, each tool, each new try after an error of the server, and the
    result. The commands, the content of files, and the raw stream stay out of the files of Koba, because they can have a
    secret. Claude Code keeps the full conversation itself. The tab shows the start of each command. The current step
    shows the last 3 events, and "Details of this run" shows more. The page has no keys for such a tab.
111. **A sign of life of a tool is not a new line for the watch.** Claude Code sends one each 30 seconds, also for a command that
    hangs. So the limits of 84 stay.
112. **The cost of a step is the last total of its conversation,** now also on Rex. The total of Claude Code has the earlier
    turns of a resumed conversation, so Koba does not add them.

What waits, what ends it, and the longest time:

| State | What ends it | Longest time | What the owner sees |
|---|---|---|---|
| Claude works | The end of its program with a result, or the watch | 15 minutes without a line, 4 hours in all | The last events |
| Claude uses a tool, or has a background command | The end of the tool, or the watch | 60 minutes without a line, 4 hours in all | The last events |
| A program works | Its status, or the watch | 60 minutes or its `Limit:` | The name of the step |
| Headless, no place in the queue | The end of another agent | The limits of the agents before it | "starting" |
| Usage limit of Claude | The reset time | The reset, at most 31 days. Without a time 12 tries, 6 hours | The text of Claude Code, and that Koba goes on |
| Overload of Claude | The next try | 12 tries, 1 hour | The error, and when Koba tries again |
| Status 10, another person or a check | This person or check | No limit. After 24 hours one notification | What it waits for |
| A question of Koba or of a step | The answer of the owner | No limit | The question, and one notification |
| No handoff after a turn | One more message of Koba, and then a failure of the step | As "Claude works" | The last events |
| No trust in the repository | The owner runs `claude` one time, and then "Go on" | No limit | The command, and one notification |
| Rex does not answer | Rex answers again | No limit, because the program can still work | After 5 minutes "Rex does not answer" |
| A run that stopped with an error | "Go on" of the owner | No limit | The error, and one notification |

## Not included

- Tabs for servers and tests that an agent starts. The item "Run servers and long commands of an agent in named tabs" has this.
- The list of steps with time, cost, and tab buttons, a button to reverse a decision, and the closing of tabs. The item "Show the steps, decisions, and tabs of a ticket, and close them at the end" has this. Until then, the agent card shows the current step, the message, the proof, and a plain list of decisions.
- A change of the state or a comment in the tracker (#3). A repository can do this with its own program.
- A different model for each step, and a limit for the cost.
- The planner and the project reviews (#31).

## Limits

- Koba proves that a test exists and that all checks passed. Only the review says if the test really shows the criterion.
- An agent has the same user account as Koba. The rules stop a mistake and not an attack, as in K17.
- The question of Claude Code about the trust in a repository still needs the owner, one time for each repository.
- A repository without checks has no evidence. Koba asks the owner before its first push.
- `.claude.json` is a file of Claude Code without a promise about its form. When the form changes, Koba finds no trust, and each run stops with this text.

## Criteria

```gherkin
Scenario: K23-AC1 One tab at a time
  Given a new Rex run
  When step 1 starts
  Then one session with the name of the ticket and one tab `01 Backlog` exist, and there is no tab for step 2

Scenario: K23-AC2 Next step
  Given a valid handoff with `done`
  When the step ends
  Then the next step starts one time, in a new tab of the same session

Scenario: K23-AC3 Small prompt
  Given handoffs of steps 1 to 6
  When step 7 starts
  Then its prompt has the instructions of step 7 and the parts in the table
  And no instructions and no parts of another kind

Scenario: K23-AC4 Program without a model
  Given `Program: mise run verify` in the file of step 9
  When step 9 starts and the program ends with 0
  Then the step has a handoff and no Claude program started

Scenario: K23-AC5 Program of the default branch
  Given a worktree that changes the `Program:` line
  When the step starts
  Then Koba runs the program of the default branch

Scenario: K23-AC6 Correction
  Given a program that fails one time
  When it ends
  Then a new Claude session gets only the failure and what it needs
  And the program runs again after it

Scenario: K23-AC7 Limit of corrections
  Given a program that always fails
  When the third correction did not help
  Then Koba asks the owner and starts no fourth one

Scenario: K23-AC8 Not needed
  Given a ticket without questions, manual tests, and a store
  When it reaches steps 4, 15, and 18
  Then they have the state "not needed", no tab, and no message

Scenario: K23-AC9 Without a question
  Given a ticket with complete evidence, a release program, and a deployment program
  When it runs from step 1 to 20
  Then Koba asks nothing and has a saved proof for the push, the release, and the deployment

Scenario: K23-AC10 Missing criterion
  Given a criterion without a test
  When step 12 checks it
  Then nothing is pushed and step 7 gets the name of this criterion

Scenario: K23-AC11 Another commit
  Given checks that passed on commit A
  When the branch is at commit B
  Then nothing is pushed and step 9 runs again

Scenario: K23-AC12 Open finding
  Given a review with an open finding
  When step 12 checks it
  Then nothing is pushed and step 11 starts

Scenario: K23-AC13 Outside the ticket
  Given a changed file that is not in the plan and has no decision
  When step 12 checks it
  Then nothing is pushed

Scenario: K23-AC14 The word of a model
  Given a handoff that says "tested" without a test or a command
  When the check runs
  Then the criterion has no evidence

Scenario: K23-AC15 Claude cannot act
  Given a Claude step, headless or in Rex
  When it runs `git push`, `gh release`, or the deployment program of the repository
  Then a rule refuses it

Scenario: K23-AC16 Small reason
  Given a handoff with a question without one of the four reasons
  When the agent saves it
  Then the program refuses it and tells the agent to decide

Scenario: K23-AC17 One message
  Given a question of step 3 that only step 7 needs, and another one of step 5
  When step 5 and step 6 are done
  Then the ticket has one message with both questions, and step 7 waits

Scenario: K23-AC18 One yes
  Given a yes of the owner for the release of commit A
  When the release has commit B
  Then Koba does not use this yes

Scenario: K23-AC19 Data
  Given a migration that removes a column, and a review without a way back
  When step 12 checks it
  Then Koba asks the owner

Scenario: K23-AC20 Branch protection
  Given a pull request that needs an approval
  When step 12 runs
  Then the ticket shows "waits for another person", and Koba merges nothing before the approval

Scenario: K23-AC21 Review limit
  Given 3 reviews with findings
  When the third one ends
  Then Koba asks the owner

Scenario: K23-AC22 Go back
  Given a run at step 9
  When the owner sends it to step 7
  Then a second attempt of step 7 starts, and no later step gets the old handoffs of steps 7 to 9

Scenario: K23-AC23 Bad instructions
  Given a step file that K19 refuses
  When Koba reaches this step
  Then the run stops with the name of the file, and the earlier handoffs stay

Scenario: K23-AC24 Headless
  Given a headless run
  When two Claude steps are done
  Then there were two conversations and no call to Rex

Scenario: K23-AC25 Restart
  Given a Rex step that ends while Koba is off
  When Koba starts
  Then the next step starts one time
  And after a restart during a push, a release, or a deployment, Koba first looks if the action is done, and does not repeat it blindly

Scenario: K23-AC26 Old agent
  Given an active run from before the update
  When the owner sends a message
  Then the same conversation gets it, with its old rules

Scenario: K23-AC27 A command that only reads
  Given an agent of Koba
  When it runs gh release list or gh release view
  Then no rule of Koba asks or refuses
  And each command that changes a release still has a rule

Scenario: K23-AC28 Finished its turn
  Given an agent that stops at step 11 without a question
  Then no page says "your turn", and the page says that nothing is necessary

Scenario: K23-AC29 Which step works
  Given a run at step 7
  When the owner opens the ticket
  Then the page shows step 7, who does it, and that nothing is necessary
  And each finished step shows its summary and its decisions

Scenario: K23-AC30 An early question
  Given an open question that step 7 needs, and a run at step 5
  Then the page shows the question and "before step 7", and the badge stays "works"

Scenario: K23-AC31 All recommendations
  Given two open questions
  When the owner answers one, it counts at once and the other one stays
  And one button gives the recommended answer to all open questions

Scenario: K23-AC32 Proof and tries
  Given a step 12 that waits for an approval, after a try that Koba sent back
  Then the page says "waits for another person", and shows the conditions of the proof and each try

Scenario: K23-AC33 The end
  Given a run with all steps done
  Then the page and the list show "done", with the report

Scenario: K23-AC34 Back to an earlier step
  Given a run that goes from step 12 back to step 3
  Then the page and the list show step 3

Scenario: K23-AC35 Another device
  Given a visitor that Koba does not know
  Then the page shows the question, and no button and no event gives an answer

Scenario: K23-AC36 Approval by rule
  Given a repository with the route `collaborative`, another value, a broken file, or no file
  When GitHub permits the merge and no person approved this commit
  Then step 12 waits, and `koba:push-main` pushes nothing for a file that asks for an approval

Scenario: K23-AC37 Silent session
  Given a Claude step without a new line and without an open tool for 15 minutes
  Then Koba ends its program, keeps the tab, saves the reason, and starts the step one more time
  And after the second time Koba asks the owner

Scenario: K23-AC38 Open tool
  Given a tool that still works
  Then the step has 60 minutes and not 15

Scenario: K23-AC39 Program and attempt
  Given a program that does not end
  Then Koba ends it after 60 minutes, or after the `Limit:` of the repository, and no session corrects it
  And one attempt works at most 4 hours

Scenario: K23-AC40 Usage limit and overload
  Given a turn that ends with a limit or an overload
  Then the same conversation goes on after the reset time or after some minutes, and no try is lost

Scenario: K23-AC41 Sign-in
  Given a sign-in of Claude Code that ended
  Then the run stops with one text that says `claude auth login`

Scenario: K23-AC42 Background command
  Given a turn that ends while its background command works
  Then Koba does not ask for the handoff until the next turn ends

Scenario: K23-AC43 Another person
  Given a program that waits for a person for more than 24 hours
  Then the page says it, the owner gets one notification without a text of the ticket, and nothing fails

Scenario: K23-AC44 Long push
  Given a push that ends with an error after the server took the commit
  Then the push is done, for a branch and for a tag
  And the connection has a sign of life, but an SSH command of the owner stays as it is

Scenario: K23-AC45 A rule
  Given a program that a rule stops, for example a push to main in a repository that asks for an approval
  Then Koba asks at once with the reason, and no session of Claude starts

Scenario: K23-AC46 Rex does not answer
  Given a step on Rex, and a Rex server that does not answer
  Then the step does not fail, and its limits do not count
  And after 5 minutes the page says it, and the step goes on when Rex is back

Scenario: K23-AC47 Notifications
  Given a run that needs an answer, failed, or is done
  Then the owner gets one notification, without a text of the ticket
  And the configuration can turn it off

Scenario: K23-AC48 No checks
  Given a repository without checks and without a program for step 9
  Then the form and the page say before step 12 that Koba will ask

Scenario: K23-AC49 Structured result
  Given a Claude step on Rex or headless
  When its session ends with a structured output
  Then this output is the handoff, and the tab shows readable text and no JSON

Scenario: K23-AC50 A wrong output
  Given a structured output that the schema permits and Koba does not
  Then the hook refuses it with the name of each wrong part, and Koba does not get it

Scenario: K23-AC51 No output
  Given a session that ends without an error and without a structured output
  Then Koba asks one time in the same conversation, and then the step fails

Scenario: K23-AC52 One schema
  Given each step from 1 to 20
  Then its schema permits only what the check of Koba knows, and asks for what the later steps need

Scenario: K23-AC53 Trust
  Given a repository without the trust of the owner
  Then no session starts, and the run stops with the command that asks for the trust

Scenario: K23-AC54 Live events
  Given a session that works
  Then the page shows its texts and its tools, and no command and no content of a file
```
