# Evidence for K22: detect and correct the configuration of one repository

Date: 2026-12-26. The code of this change, on macOS, in a temporary workspace with a clone of the
public repository `NakamaDevs/koba` and its own `koba.json`.

- A dry run found the tracker, the default branch, the branch names, the worktree folder, and the 25
  statuses of the board. It showed no project, because this repository has none. The file was the same
  before and after.
- A real agent got this request: "Our worktrees go in a folder with the name copies beside the clone,
  and Stale tickets are for the owner to test by hand". It proposed `"worktrees": "../copies"` and
  `"Stale": "Manual testing"`. The full run took 14 seconds. The file changed only after `yes`.
- When the agent failed, because mise did not trust the new clone, the command showed the error and
  the draft stayed.

A defect that this trial found: `y` also saved the file. A `y` for a proposal that had failed then
counted as `yes`. Now only the full word `yes` saves.

The first trial wrote a new `koba.json` in the folder of the worktrees of this repository, because
the test environment does not read `KOBA_WORKSPACE`. That file is removed. The real `koba.json` of
the workspace did not change.

Not tested: a Linear project on a real workspace, a real agent (K17) in a new folder, and an agent on
another computer with these values.

```text
NakamaDevs/koba: this is what I found.

  tracker         GitHub issues  (GitHub, open issues: 11)
  project         not found
  default branch  main  (Git, origin/HEAD)
  branch names    {type}/{ticket}-{title}  (Git, 4 of 4 branches with a ticket)
  worktrees       ../copies  (you, not saved yet)
                  Koba found: .worktrees (Git, 1 of 1 worktrees)
  statuses        Stale = Manual testing (you, not saved yet)
                  The same name in Koba: Todo, Needs spec, In Progress, ...
```

## Before the release of 0.18.0

A dry run on the computer of the owner, after the rebase on 0.17.0, for two real repositories: Koba,
and one that has its tickets in Linear. For the second one, the command showed Linear as the tracker,
the correct project, and the real states of its team. The state `Backlog` got the meaning `Todo` from
its type in Linear. `koba.json` had the same checksum before and after.
