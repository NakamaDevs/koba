# Changelog

## [Unreleased]

### Added

- Koba takes a ticket through steps 1 to 20 by itself. Each step is a program or a new, small Claude
  session, in Rex with one tab for each step. Koba pushes and releases only with complete evidence,
  and asks only when the ticket does not answer something.
- The ticket page shows which step works, what each finished step did and decided, and the proof of each
  push and release. A question says before which step Koba waits, and one button accepts all
  recommendations.
- Koba merges a pull request without an approval only when `.nakama/delivery.json` says `solo` or `agent`,
  or when `.koba/steps/12.md` says `Program: koba:pull-request without-approval`.
- A program that ends with status 13 says that a rule forbids its action. Koba then asks at once, and
  starts no correction. After an error of a push, Koba looks if the server has the commit.
- A Claude step gives a structured result, and Koba refuses a wrong one at once. The tab shows readable
  text, and the ticket page shows what the session does now. The program of a finished step ends.
- Koba starts no session of a step when Claude Code does not have the trust of the owner for the repository.
- One notification says when a run with steps needs an answer, failed, or is done.
  `KOBA_NOTIFICATIONS=off` turns all notifications off.
- The page says when Rex does not answer for 5 minutes. The form and the page say at the start when a
  repository has no checks, because Koba then asks before the push.
- The first line of a step file can name a program, for example `Program: mise run verify`. The next
  line can give it more than 60 minutes, for example `Limit: 120 minutes`.
- No step hangs for ever. Koba ends a silent session after 15 minutes, a command or a program after 60
  minutes, and an attempt after 4 hours. It tries one more time, and then it asks.
- After a usage limit or an overload of Claude, the same conversation goes on by itself. When the sign-in
  ended, the page says `claude auth login`.

### Changed

- The form to start an agent has no "May push", and starts at step 1. An active agent from before this
  version keeps its conversation and its rules.

### Fixed

- An agent that stopped without a question shows "finished its turn" and not "your turn". The page
  says that nothing is necessary.
- An agent in Rex can run `gh release list` and `gh release view` without a question in the terminal.
- The icons of five warnings are visible again: the message of an error, an error in `koba.json`, the error
  of a run, the error before a report goes out, and "check first". A test finds an icon name that does not
  exist.

## [0.21.0] - 2026-12-26

### Added

- The page "Sessions" shows the agent sessions in local Entire checkpoints, by day, with the title, the agent,
  the model, the tokens, and the branch. Koba reads them every 30 minutes, without the network and without a
  change of the repository.
- The page says which checkpoints are not on this computer, and shows a `git fetch` command to get them.
- The page of one session shows its prompts, responses, tool calls, subagents, and checkpoints. It has filters
  with counts, "Save as default", a jump to a checkpoint, and links to the tickets of its commits.
- "Download the transcript" gives the raw file of a session.
- `KOBA_TRANSCRIPT_ACCESS` says who can open the agent sessions. The default, `local`, permits only this
  computer.

## [0.20.1] - 2026-12-26

### Fixed

- A ticket shows "waiting answer" only for a real open question. The state of an active agent decides
  the badge, "Waiting for you", and Home. Without an agent, a requirement in the text of an issue is
  not a question now.
- A closed issue, and an issue that is "Done" on the board, shows "done", also when the last step of its
  agent was an earlier one.

## [0.20.0] - 2026-12-26

### Added

- The top menu has "Plan". The page offers each repository with a clone on this computer, and shows the
  last plans of all repositories.

### Changed

- The planner is not on the Tickets page now. The link "Plan new work" there opens the Plan page with the
  same selected repositories.
- An error of the planner keeps your text and the selected repository.

## [0.19.0] - 2026-12-26

### Added

- The planner writes its drafts with the rules of `.koba/spec.md` and `.koba/plan.md` of a repository,
  and of the same files in a part. The Steps page shows these files.
- A draft shows the parts of the repository that it changes. You can correct them, write the drafts
  again for them, and the ticket names them in the line `Parts:`.

## [0.18.2] - 2026-12-26

### Changed

- An agent works only on its own ticket. For other work, it says that you start a new agent, so that
  a conversation stays short and costs less.

### Fixed

- The page of a ticket shows the active agent, also when a later start failed.

## [0.18.1] - 2026-12-26

### Changed

- The question of an agent is shorter. The whole box of an answer is the button, and only an answer
  that you cannot undo says so. What waits and what continues are in "Context".
- A ticket says one time that it needs your decision. Before, it said it three times.

## [0.18.0] - 2026-12-26

### Added

- `mix koba.setup --repository owner/name` shows what Koba found for one repository, with the source
  of each value: the tracker, the project, the default branch, the branch names, the worktree folder,
  and the statuses. You correct a value by hand, add a file, or ask an agent in plain words. Only
  `yes` writes `koba.json`.
- A repository can have its own `default_branch`, `branch_names`, `worktrees`, and `statuses` in
  `koba.json`. New worktrees of agents and the tickets use them. An older Koba refuses a file with
  these fields, so update Koba first.

## [0.17.0] - 2026-12-26

### Added

- A ticket shows the question of an agent as a decision: what it asks, each answer with its result,
  the recommended one, and the context. One click sends the answer to the same conversation.
- An agent asks with the program `ask`, which checks each part of the question. Koba keeps each
  question with its answer, or with how it closed.
- Each state of an agent has one sentence that says what you must do.
- Home, the tickets, and the Agents page show an open question in one line with a link.
- `KOBA_SESSION_PREFIX=test-` gives the Rex sessions of a second Koba server another name.

### Fixed

- The message of an agent goes away when you answer it, or when the agent works again.
- The message of an agent shows its Markdown: bold text, lists, links, tables, and code. It has no
  HTML of its own, no image, and only `https` links. The lists show it in one line of plain text.
- The first line of the message has no wrong indent.
- After a new start of Koba, a ticket keeps the last message of a headless agent.
- A quick message to a headless agent waits for the end of its last program.

## [0.16.1] - 2026-12-26

### Changed

- The pages show at once what an agent on this computer does, also when you write in its terminal.
  Each hook of the agent now tells Koba that there is news. Before, Koba looked every 3 seconds.

### Fixed

- The change of a file in a worktree does not load your open pages again.

## [0.16.0] - 2026-12-26

### Added

- When the default place is Rex, each plan and each report of a review runs in a Rex session of this
  computer. The session shows what the model writes and which files it reads, and it closes at the
  end. The model has the same limits as before, and gets no key of your shell.

### Fixed

- A push from a worktree runs the tests on temporary repositories only. Before, Git gave the tests
  the folder of the real repository, and they changed its configuration.

## [0.15.2] - 2026-12-26

### Changed

- An agent in Rex waits only for a decision of the owner: a push, a pull request, a merge, a release,
  or a real question. Koba refuses each other permission question at once, and the agent finds a
  simpler way.
- An agent keeps the name of its Rex session.

## [0.15.1] - 2026-12-26

### Added

- A repository keeps the instructions of the steps in `.koba/steps/`, and a part of a monorepo can
  add its own. An agent gets them after the text of Koba, and the later text wins. The line
  `Parts: apps/web` in a ticket names the parts.
- The Steps page shows each text with its source, and the files of the selected repository.

## [0.15.0] - 2026-12-26

This release is empty by mistake. Use 0.15.1.

## [0.14.2] - 2026-12-26

### Fixed

- "Open in the Rex app" also brings the app to the front.

## [0.14.1] - 2026-12-26

### Fixed

- "Open in the Rex app" works when more than one Rex app is connected. It uses the one of this
  computer.
- The step of a ticket follows its agent, on the ticket and in the lists. Before, it stayed at
  "Backlog" until the next read of Git and the board.

## [0.14.0] - 2026-12-26

### Added

- Plan new work at the top of a repository. Write an idea, and Koba makes drafts of backlog items,
  each with a spec and a plan. Change them by hand, or ask for a change.
- Add a draft to Backlog or to Todo in Linear or in GitHub, move it to Todo, and start an agent.

### Security

- The model that plans only reads files. The usual places of keys are closed for it.
- Koba makes a ticket only after a click, and it never sends the request a second time by itself.

## [0.13.0] - 2026-12-26

### Added

- Start an agent for a ticket: from the ticket, from each list of tickets, and from Home. It works
  in the worktree of the ticket, headless or in a new session on a Rex server.
- The ticket shows the state of the agent, its step, and its last answer. You can write to it, send
  it to a step, see its terminal, send a key, or stop it.
- The Agents page has the last agents, the Rex servers that Koba finds, and the default place. It
  can start the Rex server of this computer on the tailnet.
- The Steps page changes what an agent does in each of the 20 steps, for all repositories or for
  one. A step can be skipped.

### Security

- Without a yes, an agent cannot push. A merge and a release always need the owner.
- Koba starts an agent only for this computer, or for a person that Tailscale names.

## [0.12.1] - 2026-12-26

### Changed

- Koba does each of its regular reads every 30 minutes. Before, it read the tickets and the pull
  requests every 5 minutes, the workspace every 10 minutes, and the leftovers and the repository
  tasks every hour. "Run now" still reads at once.

## [0.12.0] - 2026-12-26

### Added

- Each kind of work has its own queue: checks, network, reports, and Discord. A check starts
  only when the processor has free time, and runs with a low priority. The page shows the queues.
- Up to 3 runs go at the same time. A second run of a task, or another step in a run that works,
  waits in a list, and the page can remove it.
- A dry run of "Publish to Discord" shows the exact message and sends nothing.

### Changed

- Projects with the same repository share its checks in a run.
- The trace shows one line for each project, and the page gets the parts, the report, and the
  output only when they are open.

## [0.11.1] - 2026-12-26

### Added

- `OSHABERI_API_TOKEN` can be a reference to 1Password. Koba reads the token at each start.

## [0.11.0] - 2026-12-26

### Added

- Run one step of a review by hand, for one project or for all that skipped it. The workflow
  and the trace say that the step ran by hand, when, and what its state was before.
- "Publish to Discord" by hand: Koba shows each thread, waits for a confirmation, and sends
  the report through Oshaberi. It needs `discord` in `koba.json` and `OSHABERI_API_TOKEN`.

### Changed

- The page of a task reads its data at most two times each second during a run.

### Fixed

- A regular read that broke stayed "running" in the history.

## [0.10.0] - 2026-12-26

### Added

- The page of a task has the trace of each run: every piece of work with its start, its time,
  and its log. The log grows while the program runs.
- Metrics: the time of each run, the usual time and the failures of each check, and the
  tokens and the cost of the reports.
- Warnings when a task gets slower, gets worse, or is stuck, on the pages and as a
  notification of macOS.

### Changed

- Koba keeps every run. Before, it kept the last 50.

## [0.9.0] - 2026-12-26

### Added

- A repository defines its checks itself, as `mise` tasks that start with `checks:`. A review
  runs them one by one, and shows the step that runs now, its code, its output, and its time.
- A page with every `mise` task of every repository and its code, with a search.
- The page of a task shows the code of each step of Koba: queries, commands, and the prompt.

### Changed

- `checks` in a task of `koba.json` is now optional. Without it, the repository decides.

## [0.8.0] - 2026-12-26

### Added

- A Tasks page with all that Koba does at fixed times: its regular reads, and reviews from
  `tasks` in `koba.json`. Each task can start by hand, and its page shows the workflow, the
  step that it is at, each project, and the last runs.
- Daily and weekly reviews of each active Linear project. Koba runs the `mise` checks of its
  repositories in its own copy, and a Claude model without tools writes a short report. The
  reports stay in Koba: nothing goes to Discord yet.
- Specs for K8 and K9, an index of all specs, and a page about the project board. The
  older specs now say what later releases changed.

## [0.7.2] - 2026-12-25

### Fixed

- A stage from a pattern reads "on a branch integration/*", not as the name of a branch.

## [0.7.1] - 2026-12-25

### Fixed

- Work that a force-update removed from a branch shows "no longer on dev", for
  example. Koba 0.7.0 said that it was still there, and could show its local branch as
  "safe to clean" although no other branch had the work.
- "Safe to clean" needs a proof in Git for each part of the way to a stage. A name of a
  branch is not sufficient.
- The pages are faster with thousands of merged pull requests.

## [0.7.0] - 2026-12-25

### Added

- `flow` in `koba.json` names the branches in order, and the pattern of a production
  tag. Koba shows how far the merged work of each ticket is: on an integration
  branch, on a development branch, on main, or in production. It follows squash merges.

### Changed

- The steps use the stage of the merged work: 12 before main, 13 on main, and 19 in
  production.
- A commit that a merged pull request has is no longer "not merged", and its branch
  can be "safe to clean" after a squash merge.

## [0.6.0] - 2026-12-24

### Added

- Each ticket shows its pull requests from all repositories: open, draft, stuck
  with the reason, or merged. Koba finds them by the link in the tracker, the
  branch name, and the title.

### Changed

- The developer dashboard at `/dev/dashboard` is off by default.

## [0.5.1] - 2026-12-24

### Fixed

- Tickets load when the GitHub token has no `read:project` scope. Only the board
  status is then not known, and the log says so.
- `mix koba.setup` also finds a completed Linear project that still has open issues.

## [0.5.0] - 2026-12-24

### Added

- `linear.tickets: "active"` in `koba.json` reads only the current cycle and the
  started tickets, for a workspace with thousands of tickets.
- A ticket number in a branch or worktree finds its Linear issue, also when
  `koba.json` does not have the project of the issue.
- `skip_folders` in `koba.json` names folders that are not a part of the workspace.

## [0.4.0] - 2026-12-24

### Added

- `koba.json` describes a workspace: the trackers, the submodules, and the related
  repositories of each repository. Keep it in the root repository.
- `mix koba.setup` finds these values and writes the file. It keeps what you wrote.
- Tickets from Linear, next to GitHub issues. One repository can have more than one
  Linear project, and one project can belong to more than one repository.
- Branches such as `feature/app-7-example` match the Linear issue, also when the
  issue moved to another team.
- The Map page shows the repositories that work together.

### Changed

- Home shows a card only for a repository with work in progress.
- Tickets shows the first 150 tickets. Those that nobody started are last.
- Koba saves only the tickets that changed.

## [0.3.0] - 2026-12-24

### Added

- Home shows what waits for you and what is in work, in all repositories.
- Koba reads the tickets of each repository that has open issues on GitHub.
- The Tickets page has a filter for one or more repositories. The address keeps it.
- Each repository has a link to its tickets in Koba and a link to GitHub, also with
  a right-click on its name. Select more than one to open them together.
- A repository that tracks its work in Linear shows its Linear project.
- Local settings for the workspace and the GitHub owners, in `mise.local.toml`.

### Changed

- The address of a ticket has its repository: `/tickets/owner/name/1`.
- Koba compares local work with the default branch of each repository.

## [0.2.0] - 2026-12-24

### Added

- Show the closed tickets that left worktrees or branches on this computer, with
  their size, and say which are safe to clean. Koba removes nothing.
- Show the size of the caches that all worktrees share.

### Fixed

- A ticket that waits for a release or a deploy does not show "Released" or
  "Deployed". Each step has the name of its work.

## [0.1.0] - 2026-12-24

### Added

- Read the open issues of one GitHub repository, with no write request.
- Infer a state for each issue from its board status, comments, and tags.
- Show "Waiting for you" and the evidence for each state on a local page.
- Keep each state in PostgreSQL through one durable Jido agent for each issue.
- Show each repository of the workspace with its children, activity, open issues,
  and pull requests.
- Show the local work of a ticket that is not in `main`.
- Show the step of each ticket, from 1 (backlog) to 20 (published and reported).
- Give each state a color, and each wait an icon above its text.

### Changed

- The interface uses shadcn components from SaladUI. daisyUI is removed.
- A menu selects the light, dark, or system theme.

### Fixed

- The page had no styles, because macOS stopped the Tailwind 4.3.0 binary.
  Koba uses Tailwind 4.3.5, and `mise run verify` builds the stylesheet.
