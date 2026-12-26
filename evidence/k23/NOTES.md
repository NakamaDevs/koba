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

Not tested: the real Claude Code and a remote Rex server. The real Rex did not
get a restart of Koba or a closed tab. `runner_test.exs` tests both with a false `rex`.

## The pages in a real browser, 2026-12-26

Chromium 139 through Playwright, with the code of this change. The server had its own port, its own
database, no reads of a tracker, and only synthetic tickets. The server and the database are gone.

- **All pages** (six states of a ticket, the form, Agents, tickets, and Home) at 375 and 1280 pixels, in
  light and dark mode: no horizontal scroll, no double ID, no error in the console, and no request
  to another server.
- **Keyboard:** Enter on the recommended answer closed the question. The focus went to the state of the
  agent, and step 4 showed the answer.
- **Defects that this look found, now corrected:** the line of the proof ended with "truefalse", and a
  stopped run had a second list that said "Step 1 of 20".

| Picture | What it shows |
|---|---|
| [working-375-light](working-375-light.png), [working-1280-dark](working-1280-dark.png) | Step 7 works |
| [question-375-light](question-375-light.png), [question-1280-dark](question-1280-dark.png) | Koba waits for two answers |
| [early-1280-light](early-1280-light.png) | A question that does not stop the work yet |
| [answered-375-light](answered-375-light.png) | The same ticket after the answer |
| [person-open-1280-dark](person-open-1280-dark.png), [person-open-375-light](person-open-375-light.png) | The proof, the tries, and a wait for another person |
| [failed-375-dark](failed-375-dark.png) | An error, with "Go on" |
| [done-1280-light](done-1280-light.png), [done-375-dark](done-375-dark.png) | The end, with the report |
| [start-375-light](start-375-light.png), [start-1280-dark](start-1280-dark.png) | The form |
| [agents-1280-dark](agents-1280-dark.png) | The list of agents |

Not tested: a real ticket from these pages, a screen reader, and `mise run verify` as one command.

## After the review of the release, 2026-12-26

- **Claude Code 2.1.358 against a false API on this computer,** in a terminal and with `--print`, with no real
  account. The errors 429, 529, and 401 give the hook `StopFailure` with `rate_limit`, `server_error`, and
  `authentication_failed`. A turn with a background command gives `Stop` with `background_tasks`. After
  the command, `UserPromptSubmit` and a second `Stop` come without a person.
- **A real Rex on this computer,** with two sessions with the prefix `test-`, now closed. Koba ended a program that
  ignores `TERM`, `INT`, and `HUP` after 6 seconds, and the tab kept its text. A session after a limit took the
  text of Koba. Three times `ctrl+c` ended Claude Code.
- **Tests:** all 512 tests passed, in 5 parts. One test of the watch failed one time, because its limit of
  1 second was too short for a busy computer. It has 3 seconds now, and passed 3 times.

Not tested: a real usage limit of a subscription, a remote Rex server, and `mise run verify` as one command.
No code of a page changed, so there are no new pictures.

## Findings 5 to 7, rules, and checks, 2026-12-26

- **Long push:** `action_test.exs` uses a false `ssh` that ends with an error after the server took the
  push. A real push with a hook of more than some minutes was not tested.
- **Rules:** a repository with the route `collaborative` stops at step 12 with one question, and no session
  of Claude starts (`runner_test.exs`). A refusal by the real rules of GitHub was not tested.
- **Rex, notifications, and checks:** `watch_test.exs`, with a false `rex`. With the code turned off, these
  tests fail. No test shows a real notification of macOS.
- **Browser:** Chromium through Playwright, with an own port, an own database, and synthetic tickets, at 375
  pixels in light mode and 1280 in dark mode. No horizontal scroll, no double ID, no error in the console, and
  no request to another server. The look found an icon that does not exist and plain backticks in an answer.
  Both are corrected.

| Picture | What it shows |
|---|---|
| [rex-silent-375-light](rex-silent-375-light.png), [rex-silent-1280-dark](rex-silent-1280-dark.png) | Rex does not answer, and no checks |
| [rule-375-light](rule-375-light.png), [rule-1280-dark](rule-1280-dark.png) | A rule stops step 12 |
| [no-checks-375-light](no-checks-375-light.png), [no-checks-1280-dark](no-checks-1280-dark.png) | The form of a repository without checks |

## Finding 8, structured steps, 2026-12-26

Real sessions of Claude Code 2.1.358 with the smallest model, in a synthetic repository with a local remote. They
cost about 0.15 dollars in all.

| Case | What the real program does |
|---|---|
| `git push`, `git -C ../work push`, `rex ls`, and a named deploy program, with only the hook | Each one is refused, and the remote did not change |
| `AskUserQuestion` | The tool does not exist in this mode |
| `--resume` with a new message | The same conversation goes on, and its cost has the earlier turns |
| A turn without the output | `Stop` comes first, and then Claude Code asks for the output by itself |
| An output that the hook refuses | The agent gets the reason, and corrects it. When each one is refused, the end has status 0, `is_error` false, and no `structured_output` |
| No connection to the server | Lines `api_retry`, then `is_error` true, `error` `server_error`, and status 1 |
| A model that does not exist | `is_error` true, `error` `model_not_found`, and status 1 |
| A conversation that does not exist | `is_error` true, without an `error`, and status 1 |
| A command that does not end | A sign of life each 30 seconds. After `TERM`, status 143 and no line `result` |
| A folder without trust | The test before this work did not ask for the trust, so Koba looks for it now |

After the code, `claude.pl` ran with real sessions and the real schemas of steps 3, 7, and 10. Each one gave a result
that Koba accepts. In step 7, the hook refused a wrong evidence, and the agent corrected it.

- **A real Rex on this computer,** with one session with the prefix `test-`, now closed. After a turn without an output,
  the tab waited. A text with the keys of Rex went into the same conversation, and it knew the word of the first
  turn. The program ended after the result.
- **Tests:** all 643 tests passed, in 6 parts. `MIX_ENV=test mix compile --warnings-as-errors` and the format are good.
- **Browser:** Chromium without a window, at 375 pixels in light mode and 1280 in dark mode. No error in the console.

Not tested: a real usage limit, so also not the number of its reset, a remote Rex server, a real ticket from step
1 to 20 in this mode, and `mise run verify` as one command.

| Picture | What it shows |
|---|---|
| [live-375-light](live-375-light.png), [live-1280-dark](live-1280-dark.png) | What the session of a step does now |
