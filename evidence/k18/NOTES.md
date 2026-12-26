# Evidence for K18: plan backlog items from a prompt

Date: 2026-12-26. Koba 0.14.0, Claude Code 2.1.358, on macOS and in Chrome.

- A real prompt for this repository gave one draft in about one minute, for 0.66 USD at API prices.
  The draft names the real modules and test helpers, and says that no open ticket has this work.
- A test with a real model: a read of `.env` and of the folder of the runs was refused. A read of
  another file outside the clone was possible, so Koba closes the usual places of private data.
- The queries that only read ran against GitHub and Linear, and the fields of the requests that
  write exist in both APIs.
- The tests use a program with the name `claude`, and trackers that are not real.

Not tested: a new ticket in a real tracker. The owner adds the first one.
