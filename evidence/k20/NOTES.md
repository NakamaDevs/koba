# Evidence for K20: plans and reports in a Rex session

Date: 2026-12-26. The code of this change, Claude Code 2.1.358, and Rex 1.0.1, on macOS and in Chrome.
The server had its own port, its own database, and a repository that is not real.

- **The stream.** The flags of a plan and of a report, with `stream-json`, gave a last line of the
  type `result`. It had `result`, `is_error`, `usage`, and `total_cost_usd`, and the plan also had
  `structured_output`. The order of the fields is different from the other lines.
- **A real plan in a real session.** One small prompt, with Haiku in place of the model of Koba. The
  default place was Rex on another computer. The session `plan-koba-gh31` was on this computer, and
  the other computer had none.
- The terminal showed the sentences of the model while it wrote them, and the name and the target of
  each `Glob`, `Grep`, and `Read`. It did not show the text of a file.
- After 12 seconds the page had one draft and its summary. The session was closed, and
  `~/.koba/models/` was empty. During the run, only the user could read the folder.
- The Agents page has the new text, and saved the place. The browser console had no error.
- **Why the variables matter.** A shell that Rex starts for the owner has the keys of the owner. A
  test confirms that the model gets only the permitted variables.
- Rex removes the terminal of a program that ended, and keeps an empty session. So Koba closes the
  session also after a good end.
- The tests use programs with the names `claude` and `rex`. They prove the time limit, a stop, a
  session that the owner closes, the end of Koba, and the clean-up at the next start.

- **A real report, before the release.** The report step by hand for one project opened a session with
  the name of the project, showed the text of the model, and closed. Koba had the report, and sent
  nothing to Discord.

Not tested with the real programs: a stop, a session that the owner closes, and
a restart of Koba during a run.
