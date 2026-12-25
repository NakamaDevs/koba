# K11 evidence, 2026-12-25

- 87 repositories without a `flow`: the tickets that are on main are the same as before.
- 23 local branches showed commits that a squash merge already had. A separate check
  with `gh` and `git rev-list` gives the same new number for each of them.
- The clean-up: 180 to 197 of 451 items are "safe to clean". No branch has more open
  commits than before.
- Production tags: for 107 tickets of a repository with component tags, the result is
  the same as `git tag --contains`.
- Koba found a pull request that was merged into a branch 20 seconds after that branch
  went to main. Git and GitHub confirm that main does not have this work.
- Chrome: the Tickets page and a ticket page show the stage. Phone width was not checked.
- The page with all tickets answers in 0.95 s, and the normal page in 0.36 s.

## 0.7.0 with a real flow of integration, development, main, and production tags

- 2,202 merged pull requests were compared with Git. 61 were wrong: a force-update had
  removed their work from the branch. 22 local branches were "safe to clean" because of
  this, and they were not safe.
- 0.7.1 corrects this. Git must show each part of the way before a branch is "safe".
- The same check with 0.7.1: 0 wrong. 1,959 are the same as Git, 195 are further and
  correct (squash merges), 36 are newer than the clone, and 12 are behind.
- All 80 items that are "safe to clean" only because of the flow were checked: 0 wrong.
- Pages there: Tickets 0.27 s, one ticket 0.08 s, Home 0.10 s.
