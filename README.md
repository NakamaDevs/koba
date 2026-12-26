# Koba

Koba (工場, a small workshop) is a small software delivery center on
[Jido](https://github.com/agentjido/jido). It shows the real state of each
ticket and the evidence for it.

Koba sends no write request to GitHub or Linear, and it changes nothing in your
repositories. A review runs the checks of a repository, but in Koba's own copy.

- **Home:** what waits for you, and what is in work, in all repositories.
- **Tickets:** the open GitHub and Linear issues of all repositories, or of a
  selection. Each one has a state, a step from 1 (backlog) to 20 (published and reported), what it waits for, and
  the local work that is not in `main`.
- **Done, still on this computer:** the worktrees, branches, and build output of
  closed tickets, and which of them are safe to clean.
- **Repositories:** each repository of a workspace, with its children, its
  activity in 30 days, and its open issues and pull requests.
- **Map:** the repositories that work together, and why.
- **Tasks:** what Koba does at fixed times. Start a task by hand, open its workflow, and
  see the step that it is at. A daily or weekly review runs the `mise` checks of each
  active Linear project, and Claude writes a short report.

Koba is an early version. The steps and the state rules follow the project board
of [Atode](https://github.com/NakamaDevs/atode), so another board needs changes in
`lib/koba/tickets/`.

## Run

You need mise, Docker, and a `gh` login that can read the repository.

```sh
mise trust
mise exec -- mix deps.get
mise run server
```

Open <http://127.0.0.1:4150>. The page listens on loopback only and has no
sign-in. Koba reads the tickets, the pull requests, and the repositories every
30 minutes. "Run now" on the Tasks page reads at once.

To open Koba from your other computers, share the port on your Tailscale network
with `tailscale serve --bg 4150`. Stop it with `tailscale serve --https=443 off`.
Each device that can reach this computer can then read Koba, and start, stop, and pause
its tasks. Do not use Funnel, which is public.

Put your own settings in
`mise.local.toml`. Git ignores this file, so private names stay on your computer:

```toml
[env]
KOBA_WORKSPACE = "~/Developer/example"   # the folder that holds your repositories
KOBA_OWNERS = "example-org"              # GitHub accounts, with commas between them
KOBA_SESSION_PREFIX = "test-"            # Only for a second server: another name for its Rex sessions
KOBA_TRANSCRIPT_ACCESS = "local"         # Who can open the agent sessions: "local" or "person"
KOBA_NOTIFICATIONS = "off"               # Only if you do not want the notifications of macOS
```

### Agent sessions

The Sessions page shows the agent sessions in the [Entire](https://entire.io) checkpoints of your local
clones, with their prompts, responses, tool calls, and subagents. Koba reads only Git data on this computer. It
does not fetch, it changes nothing in a repository, and it keeps no text except a title of 120 characters.

- By default, the pages and the download open only in a browser on this computer, at `localhost`. With
  `KOBA_TRANSCRIPT_ACCESS = "person"`, a person that `tailscale serve` names can also open them. Start Koba again
  after a change.
- Koba cannot see a raw tunnel, such as SSH port forwarding or `tailscale serve --tcp`. Its requests look like
  requests from this computer. Do not make such a tunnel to Koba for a person who must not read your sessions.
- The redaction of Entire can miss secrets, and it does not cover images. Read a downloaded file before you
  share it.

### Describe the workspace

```sh
mise exec -- mix koba.setup --dry-run
mise exec -- mix koba.setup
```

This writes `koba.json` in the workspace folder. For each repository it says where
its tickets are, and which repositories work with it. Correct it by hand: the next
setup keeps your values, and Koba reads a change in a few seconds. Commit it in the
root repository of the workspace, not in Koba. `KOBA_CONFIG` can name another path.
See [the format](docs/specs/k7-workspace-file.md).

To look at one repository, and to correct it:

```sh
mise exec -- mix koba.setup --repository owner/name
```

It shows the tracker, the project, the default branch, the branch names, the worktree folder, and
the statuses, each with its source. Answer `yes`, `no`, `change default_branch dev`,
`path docs/delivery.toml`, or `ask` with plain words for an agent. Only `yes` writes the file.
See [the rules](docs/specs/k22-repository-setup.md).

When work goes through more branches than main, name them in order in `koba.json`.
Koba then shows how far each ticket is, also after a squash merge:

```json
"flow": {"branches": ["integration/*", "dev", "main"], "production_tag": "prod-*"}
```

It is for all repositories, and a repository can have its own `flow`. Koba finds
production tags in the clones and does not fetch, so run `git fetch` there.
See [the rules](docs/specs/k11-flow.md).

Reviews are in `tasks` in `koba.json`. They need the `claude` program with a login:

```json
"tasks": [{"id": "daily-review", "name": "Daily review",
           "schedule": {"every": "day", "at": "09:00"},
           "only_changes": true}]
```

A check is a program from the default branch of your repository, and it runs with your
user account. The data of the project goes to the model. Nothing goes to Discord yet.
See [all fields](docs/specs/k12-tasks.md).

Each repository defines its checks as `mise` tasks: `checks` names all steps, and each step
is a task `checks:<step>`. See [the contract](docs/specs/k13-repository-tasks.md). The page
"Repository tasks" shows every task of every repository, with its code.

Koba keeps every run with its trace, logs, and metrics in its own database. On macOS, it
shows a notification when a task gets slower, gets worse, or is stuck. See
[the rules](docs/specs/k14-telemetry.md).

A step that a run skipped can start by hand on the page of the task. "Publish to Discord"
always starts by hand. It sends a report through Oshaberi after you confirm it, and it needs
`OSHABERI_API_TOKEN` in `mise.local.toml` (a reference such as `op://vault/item/field` is best:
Koba then asks 1Password at each start, and no file has the token) and [the threads](docs/specs/k15-step-by-hand.md) in
`koba.json`.

A repository can add to the instructions of an agent with files such as `.koba/steps/07.md`, and a
part of it with `apps/web/.koba/steps/07.md`. A ticket names its parts in a line
`Parts: apps/web`. See [the rules](docs/specs/k19-instruction-files.md).

Open "Plan" in the menu, select a repository, and write an idea. Koba makes drafts of tickets from
it. See [the rules](docs/specs/k25-plan-page.md). The planner writes its drafts with the rules of
`.koba/spec.md` and `.koba/plan.md`, and of the same files in a part. You can correct the parts of a
draft before you add it. See [the rules](docs/specs/k24-planner-rules.md).

When the default place on the Agents page is Rex, each plan and each report of a review also runs in
a Rex session of this computer, where you can watch it. See
[the rules](docs/specs/k20-models-in-rex.md).

When an agent needs you, its ticket shows the question with answers that you can click. Home and the
lists show it in one line. See [the rules](docs/specs/k21-questions.md).

For Linear, set `LINEAR_API_KEY` in `mise.local.toml`. A key with read access is
sufficient. `LINEAR_API_KEY_EXAMPLE` is for the workspace `example` only.

`GITHUB_TOKEN` replaces the token of `gh`. Use a token with read access only
if you can: the `gh` token can also write, although Koba has no code that does.

## Check

```sh
mise run verify
mise run git-hooks:install   # run it before each push
```

## Design

- [K1: show the real state of each ticket](docs/specs/k1-observe.md)
- [K2: use shadcn components](docs/specs/k2-shadcn.md). Use a
  [SaladUI](https://salad-storybook.fly.dev) component before you write one.
- [K3: show each repository and the local work](docs/specs/k3-repositories.md)
- [K4: show how near a ticket is to its end](docs/specs/k4-steps.md)
- [K5: show what finished tickets left on this computer](docs/specs/k5-leftovers.md)
- [K6: show every repository, not only one](docs/specs/k6-many-repositories.md)
- [K7: one file describes the workspace](docs/specs/k7-workspace-file.md)
- [K8: read only the tickets that matter now](docs/specs/k8-active-tickets.md)
- [K9: read tickets with a token that has no board access](docs/specs/k9-token-without-boards.md)
- [K10: show the pull requests of each ticket](docs/specs/k10-pull-requests.md)
- [K11: follow work to production](docs/specs/k11-flow.md)
- [K12: see, start, and schedule tasks](docs/specs/k12-tasks.md)
- [K13: the checks and tasks of each repository](docs/specs/k13-repository-tasks.md)
- [K14: the history of each run, and warnings](docs/specs/k14-telemetry.md)
- [K15: run one step by hand](docs/specs/k15-step-by-hand.md)
- [K16: queues and dry runs](docs/specs/k16-queues.md)
- [K17: start work on a ticket](docs/specs/k17-agents.md)
- [K18: plan backlog items](docs/specs/k18-planner.md)
- [K19: instructions in the files of a repository](docs/specs/k19-instruction-files.md)
- [K20: plans and reports in a Rex session](docs/specs/k20-models-in-rex.md)
- [K21: the question of an agent](docs/specs/k21-questions.md)
- [K22: detect and correct the configuration of each repository](docs/specs/k22-repository-setup.md)
- [K23: each step as a program or a small session](docs/specs/k23-steps-to-the-end.md)
- [K24: the planner uses the spec and plan files of a repository](docs/specs/k24-planner-rules.md)
- [K25: a Plan page in the top menu](docs/specs/k25-plan-page.md)
- [K26: agent sessions from local checkpoints](docs/specs/k26-sessions.md)
- [K27: show the missing warning icons](docs/specs/k27-icon-names.md)
- [All specs, with their issues and releases](docs/specs/README.md)
- [The project board](docs/project-board.md)
- `lib/koba/tickets/rules.ex` holds the state rules. They do not use Jido.
- `lib/koba/tickets/ticket_agent.ex` is one durable Jido agent for each issue.

Jido is a beta, so `mix.exs` pins `3.0.0-beta.3` exactly.

## License

[MIT](LICENSE)
