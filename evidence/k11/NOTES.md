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
- Not checked with real data here: a flow with integration and development branches.
  The tests cover it with synthetic pull requests and real Git repositories.
