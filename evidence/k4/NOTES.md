# K4 evidence, 2026-12-24

- `red.txt`: the new tests failed before the change.
- Real data: each of the 32 open tickets has a step. Two tickets with the board
  status `Todo` show step 7 and step 8, because their worktrees have work.
- Chrome: the list, a ticket with its 20 steps, and a frame of 390 pixels.

Limits: steps 2, 5, 9, and 11 are not visible to Koba yet. Koba marks the steps
before the current step as passed, but it does not check each one.
