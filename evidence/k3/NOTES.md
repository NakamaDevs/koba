# K3 evidence, 2026-12-24

- `red.txt`: the new tests failed before the change.
- Real data: 105 repositories on the page. The read of GitHub failed with 502
  when one page had 100 repositories. With pages of 25 it was complete within
  40 seconds of a restart.
- Chrome: both pages, and a frame of 390 pixels with no sideways page scroll.
  No script error in the console.

The browser run found faults that the tests did not: columns were cut in a
narrow window, test repositories in `tmp` were in the list, and equal worktree
lines repeated. All are corrected.
