# Evidence of K23

## Tools, 2026-12-26

- Claude Code 2.1.358 changes the title of the terminal from the conversation. The variable
  `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` turns this off. Source:
  <https://code.claude.com/docs/en/env-vars.md>. Not tested in a Rex tab yet.
- `rex window new LABEL --focus=false --keep-open --cwd DIR -- COMMAND` makes a tab without focus,
  which stays open after its program. `--json` gives its ID. Source: `rex window new --help`. Not
  tested yet.

## Programs of the steps

`mix test test/koba/program_test.exs test/koba/program_git_test.exs test/koba/program_checks_test.exs`
runs `priv/work/program.pl` in real Git repositories, with false `gh` and `mise` programs. No test
used GitHub.
