# Evidence of K23

## Tools, 2026-12-26

- Claude Code 2.1.358 changes the title of the terminal from the conversation. The variable
  `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` turns this off. Source:
  <https://code.claude.com/docs/en/env-vars.md>. Not tested with the real Claude Code.
- `rex window new LABEL --focus=false --keep-open --cwd DIR -- COMMAND` makes a tab without focus,
  which stays open after its program. `--json` gives its ID. Tested with
  the real Rex, see below.

## Programs of the steps

`mix test test/koba/program_test.exs test/koba/program_git_test.exs test/koba/program_checks_test.exs`
runs `priv/work/program.pl` in real Git repositories, with false `gh` and `mise` programs. No test
used GitHub.

## A ticket from step 1 to 20 in the real Rex, 2026-12-26

A temporary test (not in the repository) used the code of Koba, Rex 1.0.1, local Git repositories, and
false `claude`, `gh`, and `mise` programs. No tracker and no GitHub took part.

- The run made one session, `test-GH-7-search`, and 14 tabs, one for each step that ran: 01, 02, 03,
  05, 06, 07, 08, 09, 10, 12, 13, 14, 19, and 20. It took 32 seconds, without a question.
- No tab closed. The names of the tabs did not change, also when a program changed the title of its
  terminal.
- The test closed the session at the end, and `rex ls` had no session of the test after that.
- The first tries stopped at step 9 with status 141 (SIGPIPE), because `event.pl` wrote to a Koba that
  was off. The tests did not show this, because Erlang ignores the signal for its programs. Now a
  test in `program_test.exs` has the signal as in a terminal.

Not tested: the real Claude Code, a remote Rex server, and a page in a browser. The real Rex did not
get a restart of Koba or a closed tab. `runner_test.exs` tests both with a false `rex`.
