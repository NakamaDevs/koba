# Evidence for K17: start work on a ticket

Date: 2026-12-26. Koba 0.13.0, Claude Code 2.1.358, and Rex 1.0.1, on macOS and in Chrome.

- A real headless agent started from the list of tickets of this repository. Koba made its
  worktree, showed "working" and step 3, and then its question. The turn cost 0.52 USD at API
  prices. It changed no file.
- A real Rex session started from the page of a ticket. Claude Code asked if the owner trusts the
  repository. The first version showed only "starting", and the owner pressed a wrong key. Now
  the ticket shows "asks you", the question, and a button for yes.
- With a real agent, a rule refused `git push`, and the hooks gave each action.
- The page found the Rex server of this computer, with its tailnet address, and the other servers
  of `rex hosts`.
- The tests use programs with the names `claude` and `rex`, and real Git repositories.

Not tested with real programs: an agent on another computer, and a full turn after the question
about trust, because only the owner answers it.
