# Evidence for K16: queues and dry runs

Date: 2026-12-26. Koba 0.12.0 on macOS with 10 cores, in Chrome, with other builds on the computer.

| | Before | Now |
|---|---|---|
| Projects of the review | 16 | 25 |
| Time | 3 min 23 s | 3 min 1 s |

- While the processor had 89% to 98% of work, no check started, and copies and reports went on.
  Later three checks ran at the same time.
- Three projects with one repository had their result from one check.
- In the browser, the longest update of the page took 22 ms and had 55 KB, and there was no long
  task. The new page has only the open parts.
- A dry run of one report showed the message, and the project can still publish it.
- The first limit used the load average. It was wrong: with a load of 33 the processor had free
  time. The limit now measures the processor.
