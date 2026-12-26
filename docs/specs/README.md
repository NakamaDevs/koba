# Specs

Each delivered part of Koba has one spec. A later spec can change an earlier one, and the
earlier one then names it.

| Spec | What it does | Issue | Release |
|---|---|---|---|
| [K1](k1-observe.md) | Show the real state of each ticket | [#15](https://github.com/NakamaDevs/koba/issues/15) | `v0.1.0` |
| [K2](k2-shadcn.md) | Use shadcn components | [#16](https://github.com/NakamaDevs/koba/issues/16) | `v0.1.0` |
| [K3](k3-repositories.md) | Show each repository and the local work | [#1](https://github.com/NakamaDevs/koba/issues/1) | `v0.1.0` |
| [K4](k4-steps.md) | Show how near a ticket is to its end | [#2](https://github.com/NakamaDevs/koba/issues/2) | `v0.1.0` |
| [K5](k5-leftovers.md) | Show what finished tickets left on this computer | [#4](https://github.com/NakamaDevs/koba/issues/4) | `v0.2.0` |
| [K6](k6-many-repositories.md) | Show every repository | [#6](https://github.com/NakamaDevs/koba/issues/6) | `v0.3.0` |
| [K7](k7-workspace-file.md) | One file describes the workspace, and Linear tickets | [#7](https://github.com/NakamaDevs/koba/issues/7), [#10](https://github.com/NakamaDevs/koba/issues/10) | `v0.4.0` |
| [K8](k8-active-tickets.md) | Read only the tickets that matter now | [#18](https://github.com/NakamaDevs/koba/issues/18) | `v0.5.0` |
| [K9](k9-token-without-boards.md) | Read tickets with a token that has no board access | [#19](https://github.com/NakamaDevs/koba/issues/19) | `v0.5.1` |
| [K10](k10-pull-requests.md) | Show the pull requests of each ticket | [#14](https://github.com/NakamaDevs/koba/issues/14) | `v0.6.0` |
| [K11](k11-flow.md) | Follow work to production | [#13](https://github.com/NakamaDevs/koba/issues/13) | `v0.7.0` |
| [K12](k12-tasks.md) | See, start, and schedule tasks | [#22](https://github.com/NakamaDevs/koba/issues/22) | `v0.8.0` |
| [K13](k13-repository-tasks.md) | The checks and tasks of each repository | [#24](https://github.com/NakamaDevs/koba/issues/24) | `v0.9.0` |
| [K14](k14-telemetry.md) | The history of each run, and warnings | [#25](https://github.com/NakamaDevs/koba/issues/25) | `v0.10.0` |
| [K15](k15-step-by-hand.md) | Run one step by hand, and publish a report | [#26](https://github.com/NakamaDevs/koba/issues/26) | `v0.11.0` |
| [K16](k16-queues.md) | Queues for the work of a review, and dry runs | [#27](https://github.com/NakamaDevs/koba/issues/27) | `v0.12.0` |
| [K17](k17-agents.md) | Start work on a ticket, follow it, and change the steps | [#11](https://github.com/NakamaDevs/koba/issues/11) | `v0.13.0` |
| [K18](k18-planner.md) | Plan backlog items from a prompt | [#28](https://github.com/NakamaDevs/koba/issues/28) | `v0.14.0` |
| [K19](k19-instruction-files.md) | Instructions in the files of a repository | [#29](https://github.com/NakamaDevs/koba/issues/29) | `v0.15.1` |
| [K20](k20-models-in-rex.md) | Plans and reports in a Rex session | [#31](https://github.com/NakamaDevs/koba/issues/31) | `v0.16.0` |
| [K21](k21-questions.md) | The question of an agent as a clear decision | [#32](https://github.com/NakamaDevs/koba/issues/32) | `v0.17.0` |
| [K22](k22-repository-setup.md) | Detect and correct the configuration of each repository | [#8](https://github.com/NakamaDevs/koba/issues/8) | `v0.18.0` |
| [K23](k23-steps-to-the-end.md) | Each step as a program or a small session, to the end | [#33](https://github.com/NakamaDevs/koba/issues/33) | not yet |
| [K24](k24-planner-rules.md) | The planner uses the spec and plan files of a repository | [#30](https://github.com/NakamaDevs/koba/issues/30) | `v0.19.0` |
| [K25](k25-plan-page.md) | A Plan page in the top menu | [#36](https://github.com/NakamaDevs/koba/issues/36) | `v0.20.0` |
| [K26](k26-sessions.md) | Agent sessions from local Entire checkpoints | [#37](https://github.com/NakamaDevs/koba/issues/37) | `v0.21.0` |
| [K27](k27-icon-names.md) | Show the missing warning icons | [#42](https://github.com/NakamaDevs/koba/issues/42) | `v0.22.0` |

## Not written yet

These issues have the status `Needs spec` on the [board](../project-board.md). The next free
number is K28.

| Issue | What the spec must decide |
|---|---|
| [#3](https://github.com/NakamaDevs/koba/issues/3) | May Koba write to the tracker. [#11](https://github.com/NakamaDevs/koba/issues/11) has the part about agents |
| [#5](https://github.com/NakamaDevs/koba/issues/5) | How the owner confirms each removal, and what Koba lists before it |
| [#9](https://github.com/NakamaDevs/koba/issues/9) | Where a saved group of repositories is kept |
| [#11](https://github.com/NakamaDevs/koba/issues/11) | Which repositories allow an agent, what it may do without a question, and the limit |
| [#12](https://github.com/NakamaDevs/koba/issues/12) | Which events start a triage, and with which read access |

## Write a spec

1. Give it the next number, and add it to the table above and to the README.
2. Write the issue, the release, the goal, the decisions, the limits, and the criteria in
   Gherkin. Give each criterion an identifier, such as `K13-AC1`.
3. Put the identifier in the name of the test. When only a browser can prove a criterion,
   say so in "Proof", and put the result in `evidence/`.
