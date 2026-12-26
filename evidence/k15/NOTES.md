# Evidence for K15: run one step by hand

Date: 2026-12-26. Koba 0.11.0 on macOS, in Chrome.

- One project of a daily review had a skipped report. The button "Run" of this project wrote
  the report. The step was "running" and then "done", with "By hand" and "Before: skipped".
  The time of the run did not change.
- "Publish to Discord" showed the projects and their threads, and what was missing. Nothing
  went to Discord. A real message is still to test, because it needs the yes of the owner.
- The page did not respond one time on this day. The cause was not the page: other programs
  gave the computer a load of 430 with 10 cores. With a normal page of 1,409 elements, an
  update had 4 KB and took 6 ms in the browser, without a long task. The page now also reads
  its data at most two times each second during a run.
- The tests are in `tasks_live_test.exs` and `publisher_test.exs`.
