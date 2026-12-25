# Project board

Koba's work is in public GitHub issues and in the
[Koba project](https://github.com/orgs/NakamaDevs/projects/6) (NakamaDevs project 6). The
board started as a copy of the board of [Atode](https://github.com/NakamaDevs/atode), so both
have the same statuses, and Koba can read both.

## Fields

- **Status:** `Todo`, `Needs spec`, `In Progress`, `Done`, and one status for each kind of
  wait. The board describes each one. [K4](specs/k4-steps.md) says which step it gives.
- **Release:** the first release that has the work, for example `v0.7.0`.
- **Target Date:** the date of delivery. The Roadmap view uses it.
- **Milestone:** one for each area: `Tickets v1`, `Workspace v1`, `Clean-up v1`,
  `Agents v1`, `Interface v1`, and `Tooling and setup`.
- **Labels:** one `component:*` label for each part that the issue touches.

Issues 15 to 20 were written on 2026-12-25 for work that was already released.

## Automations

These workflows are on, as on the Atode board:

- Each new open issue or pull request of the repository comes to the board as `Todo`.
- A closed issue becomes `Done`, and an issue that is set to `Done` closes.
- An issue that opens again becomes `Todo`.

GitHub does not set `In Progress` without a pull request, and Koba uses none, so a person
or an agent sets it. Workflows and charts have no API. Change them on the project page.

## Rules for people and agents

1. When you start an issue, assign it to `hectorddmx` and set its status to `In Progress`.
   If you stop without a result, remove the assignee.

   ```sh
   gh project item-edit \
     --project-id PVT_kwDOC3u-Dc4BxH-v \
     --field-id PVTSSF_lADOC3u-Dc4BxH-vzhvBcLI \
     --single-select-option-id 47fc9ee4 \
     --id "$(gh project item-list 6 --owner NakamaDevs --limit 200 --format json \
       --jq '.items[] | select(.content.number == N) | .id')"
   ```

   Replace `N` with the number of the issue.
2. When the work waits, set the status of that wait. Write a comment that starts with
   `**Blocked, <date>. Waits on: <who or what>.**`, because Koba reads this line.
3. Give each new issue a milestone and its labels. Use `Needs spec` until its spec exists.
4. Close the issue with `Fixes #N` in the commit. Then fill in Release and Target Date.
5. Do not set `Done` before the work is complete, because `Done` closes the issue.

`gh` needs the `project` scope: `gh auth refresh -h github.com -s project`.
