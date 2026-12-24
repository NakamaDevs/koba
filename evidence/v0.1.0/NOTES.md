## Evidence

Checked on 2026-12-24 on macOS, with Jido 3.0.0-beta.3 and PostgreSQL 18.

| Criterion | Result | File |
|---|---|---|
| K1-AC1, AC2, AC5 | Unit tests failed first, then passed | `red-rules-and-store.txt`, `red-checklist.txt` |
| K1-AC3 | A stub server received only the read query | `red-reader-and-page.txt` |
| K1-AC4 | Test with committed writes. Also `kill -9` of the running service: the page was the same after the restart | `page-before-kill.txt`, `page-after-restart.txt` |
| K1-AC6 | LiveView test | `red-reader-and-page.txt` |
| K1-AC7 | Unit test. Also a restart with a wrong token: the read failed and the page kept the last state and time | `failed-read.txt` |
| K1-AC8 | Unit tests failed first, then passed | `red-board-status.txt` |

`mise run verify`: 31 tests, 0 failures. The suite also passed with six seeds
before the K1-AC8 change.

### The comparison with Atode

The manual list is from 2026-12-22. By 2026-12-24, 5 of its 23 tickets were
closed and the board had new status values. So the list is not a valid
reference for the tickets that moved. Each difference was read by hand. One
was an error of Koba (#121, a checklist item), and it is fixed. The others
follow the new board status.

### Limits

- The start date of a wait is the date of the last board status change. Most
  Atode statuses changed on 2026-12-24, so older waits look new.
- An issue that is In Progress with no comment is `unknown`. Koba does not
  read commits or branches yet.
- Koba reads the last 10 comments of an issue and the newest 100 tags.
- The tag names of the components are fixed for Atode.

### Not checked

- The page in a browser. The checks used HTTP and LiveView tests.
- A long run of the service.
- The Gherkin format. This repository has no lint for it yet.
