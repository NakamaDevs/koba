# K26: Agent sessions from local Entire checkpoints

Issue: #37. Release: `v0.21.0`. State: built. The owner must still prove K26-AC27.
The issue has the number K22 in its text. That number belongs to
[another spec](k22-repository-setup.md), so each criterion has the number K26 here.

## Goal

I open the agent sessions of my repositories in Koba, from the checkpoints in the local clones. Koba
needs no account and no network for this, and it uploads nothing.

This is phase 1 of 3.

## Answers of the owner

1. **The title is in the local database,** with at most 120 characters. The owner accepted this on
   2026-12-26. Without it, Koba must read each large transcript again after each start.
2. **The pages are closed for other devices by default.** The owner accepted this on 2026-12-26.

The owner left the other questions of the issue to the agent. These are the choices:

3. **`person` is sufficient as the second value of the setting.** K17 uses the same rule.
4. **A response that also has thinking is an intermediate step,** and it is hidden at first. The page
   shows the number of hidden entries, so nothing disappears without a sign.
5. **The time limits of the issue stay.** Decision 17 has them. A measurement can change them.

## The format

Koba reads checkpoints that [Entire](https://entire.io) writes. A look at a real clone on 2026-12-26
gave these facts. It read names of fields, types, and counts only.

| Point | Result |
|---|---|
| Ref | `refs/entire/checkpoints/<shard>/<ULID>` names a commit. The shard is the last two characters of the ID |
| History | The commit of a ref can have a parent that no ref names. Koba reads only the commit of the ref |
| Files at the top | `metadata.json`, and `tasks/<tool_use_id>/` with `task.json` and `agent-<id>.jsonl` |
| Files of a session | `0/metadata.json`, `0/full.jsonl`, `0/transcript.jsonl`, `0/content_hash.txt`, and sometimes `0/prompt.txt` |
| `sessions[]` | Has the paths `metadata`, `transcript`, `compact_transcript`, `content_hash`, and `prompt`. A path starts with `/`, and that is the top of the checkpoint. An absent `prompt` is an empty text |
| Parts | `full.jsonl`, `full.jsonl.001`, and so on. A part ends at the end of a line, but it can have no newline there |
| Order | In each session, a newer ULID also has a newer `created_at` and a transcript that is not smaller |
| Cumulative | The newest transcript starts with the bytes of the older one, in each pair that was read |
| `checkpoint_transcript_start` | A number of lines of the full transcript. It is absent in most first checkpoints, and also in some later ones |
| `session_token_usage` | For the full session: it never gets smaller. It is often not the sum of the `usage` fields in the transcript |
| `token_usage` | For one checkpoint. It can be absent |
| Subagents | The newest checkpoint has the older subagents in only 1 of 15 sessions |
| `checkpoint_remote` | In `strategy_options` of `.entire/settings.json`: `{"provider": "github", "repo": "owner/name"}` |
| Trailer | `Entire-Checkpoint: <ULID>` in a commit. Some of these IDs have no local ref |

| Thinking | Most `thinking` blocks have an empty text. 3,560 of the 5,023 responses with a text also have such an empty block |
| Prompts during work | A prompt that a person writes while the agent works is only in an `attachment` record of the type `queued_command`. 161 of 600 prompts are there |
| Record types | 23 types. Only `user`, `assistant`, `ai-title`, and `queued_command` have something to show |

The real data had no checkpoint with two sessions, no ID in lower case, no legacy branch, and one
agent only. The synthetic data covers the first three.

## Decisions

**Access**

1. The session pages and the download open only for a direct request on this computer. All of these must
   be true: the peer address is loopback, the host is `localhost`, `127.0.0.1`, or `::1`, and there is no
   header of a proxy (`forwarded`, `x-forwarded-*`, `x-real-ip`, `tailscale-*`).
2. `may_act` of K17 is not sufficient, because it also accepts a person that Tailscale names. The sessions
   get their own check.
3. The setting is `KOBA_TRANSCRIPT_ACCESS` in `mise.local.toml`. `local` is the default. `person` also
   permits a person that Tailscale names. Another value works as `local`. A change needs a restart, and no
   page can change it.
4. A refused request gets a page that says why. It has no title, count, or repository name.
5. Logs, errors, and the runs on the Tasks page have only counts and kinds of errors. They have no title,
   text, or session ID that this feature writes. In development, Koba sends its logs to each open browser,
   so this rule is important.

**Read**

6. Koba reads with `git for-each-ref`, `git cat-file --batch`, `git ls-tree`, `git log`, and `git config`.
   Each call has `--no-optional-locks`, `-c protocol.allow=never`, and `GIT_NO_LAZY_FETCH=1`. Without these,
   a partial clone could fetch a missing object from the server.
7. IDs compare without case. For a session, the checkpoint with the newest ULID gives the transcript. The
   older ones give only their position and data.
8. Koba uses one clone for each repository, as on its other pages. It uses a submodule only when there is
   no clone. Worktrees share the refs of their clone. A repository without a GitHub remote has its folder as
   its name.
9. The paths in `sessions[]`, the settings, and the transcript are untrusted. Koba refuses a path with `..`
   or a control character. It removes one `/` at the start, and refuses an empty part of a path.
10. Claude Code sessions use `full.jsonl` and its parts, in the order of their numbers. When this file is
    absent, or the agent is another one, Koba uses `transcript.jsonl` and says that thinking is absent.
11. An unknown record type or a broken line does not stop the read. The page shows the number of lines that
    it left out.
12. When a repository has `.entire/settings.json` or a checkpoint trailer, but no local ref, the page shows a
    `git fetch` command. The command has no `+`, so it does not force a change of a local ref. A test with
    Git 2.54 confirmed this. Koba makes it only from a remote name or an `owner/name` that is valid, and
    never runs it. Koba cannot know without the network if the server has the refs, and the page says so.

**Index and speed**

13. The database keeps the index: IDs, commit SHA, repository, branch, agent, model, times, tokens, changed
    files, counts, commits, issue numbers, and the title of at most 120 characters. It keeps no other text.
14. The list comes from the metadata first. Koba then reads the titles in the background, one session at a
    time. Until then, a row says "Title not read yet".
15. A result is saved by commit SHA and by the version of the rules. A new SHA or a new version causes a new
    read.
16. The raw text of an open session stays in memory only, for at most 2 sessions. It goes away 5 minutes after
    the last page closes. Koba decodes it line by line, and the page gets at most 50 entries at a time.
17. The time limits are below. Measure them with synthetic data of this size, and then on the computer of the
    owner. The evidence has only the numbers.

    | What | Limit |
    |---|---|
    | Sessions page from the index | 500 ms |
    | First index of 1,000 checkpoints, without titles | 10 s, in the background |
    | Next read without a change | 1 s |
    | First entries of a session of 60 MB | 5 s, with a sign that it loads |
    | More entries, a filter, or a jump in an open session | 500 ms |

**Filters and counts**

18. One response is one unique assistant `message.id`, also when it has more than one line.
19. An intermediate step is a response that has thinking or has no text. It is in the count of the responses.
    It shows only when both filters are on.
20. Tool calls are all `tool_use` blocks except subagents. The groups are File edits (`Write`, `Edit`,
    `NotebookEdit`), Bash, Read, Skills, and Other. The sum of the groups is the count of the tool calls.
21. Subagents are `Agent` calls. The calls inside a subagent are not in the counts of the session.
22. "Entire" is a part of the calls above: a Bash call that runs the program `entire`, or a skill with
    `entire` in its name. This is Koba's own rule.
23. Prompts and Runtime messages use the first rule that fits. A user record with only tool results is in
    neither group.

    | Order | Record | Group |
    |---|---|---|
    | 1 | `origin.kind` is `human` | Prompt |
    | 2 | `origin.kind` has another value, also an unknown one | Runtime message |
    | 3 | `isMeta` or `isCompactSummary` is true | Runtime message |
    | 4 | the text starts with an injected tag, such as `<command-message>`, `<command-name>`, `<local-command-stdout>`, `<task-notification>`, or `<system-reminder>` | Runtime message |
    | 5 | all other text | Prompt |

24. Default: prompts, responses, checkpoints, and subagents are on. Runtime messages, intermediate steps, and
    tool calls are off. "Save as default" keeps the selection in the database, for all sessions.

**Page**

25. `KobaWeb.Markdown` shows the text. It already removes raw HTML, images, and unsafe links. An image shows
    as "Image, not shown".
26. A tool call is closed. Its input and result load when I open it. The page shows at most 64 KB of each, and
    the download has the rest.
27. The page always says: "Redaction can miss secrets, and it does not cover images. Read the file before you
    share it."
28. The download has the parts of `full.jsonl` as one file, or `transcript.jsonl` when Koba uses that file. The
    bytes stay the same, except for a missing newline between two parts. It includes broken lines and image
    data.

### Small decisions

29. **Koba looks for a subagent in each checkpoint of the session,** the newest first. The check showed that
    the newest one seldom has all of them. `tasks/` is at the top of the checkpoint, so the ID of the call
    says to which session a subagent belongs.
30. **The position of a checkpoint is its `checkpoint_transcript_start`.** When it is absent, the first
    checkpoint of a session starts at line 0, and a later one gets its place from `created_at`.
31. **The tokens come from `session_token_usage` of the newest checkpoint,** and the page says that Entire
    counted them. The sum of the transcript is often another number, and Koba cannot say which one is right.
32. **`git ls-tree` runs without the sizes.** In a partial clone, Git needs the object itself to say its size,
    so the list of the files would fail.
33. **A checkpoint with a problem stays in the result,** with the kinds of its problems: `missing` (the object
    is not on this computer), `broken` (not the expected JSON), `path` (a refused path), or `large`. One
    problem does not hide the other checkpoints or the other session.
34. **A metadata file has a limit of 8 MB.** The data is untrusted, and Koba keeps this file in memory.
35. **A checkpoint without a good `created_at` gets the time of its ULID.** The two times were at most some
    minutes apart.
36. **Koba accepts only a ULID as an ID.** Another text in a trailer or in the name of a ref is not a
    checkpoint.
37. **The fetch command uses the `checkpoint_remote` of the settings,** and without it a remote of the clone,
    `origin` first. It has the same form as the address of the clone: HTTPS or SSH. An address in the Git
    configuration can have a password, so Koba never shows it. When `checkpoint_remote` is there but is not
    valid, there is no command, and Koba does not guess another one.
38. **The command has `--no-tags`,** because a fetch can otherwise also bring new tags.
39. **Git gets only the variables of `Koba.Command.kept/0`.** So it gets no key of Koba, and a variable such
    as `GIT_DIR` or `GIT_ALLOW_PROTOCOL` cannot change the read. Koba drops the error text of Git, because it
    can have a path or an ID.
40. **An empty thinking block is not thinking.** So rule 19 makes a step only from a response with thinking
    that has a text, or from a response without a text. Without this, the default filters would hide 71% of
    the answers, and there would be no thinking to read in them.
41. **A `queued_command` counts as a user record,** with the same rules for its group. Without it, the page
    would lose 27% of the prompts.
42. **Rule 4 of the prompts also has** `<command-args>`, each `<local-command-...>`, `<bash-input>`,
    `<bash-stdout>`, `<bash-stderr>`, and the text `[Request interrupted by user`. Claude Code writes all of
    them. Another tag is normal text, because a person can write about HTML.
43. **The lines left out are the broken ones, those of an unknown type, and those of a sidechain.** Koba has a
    list of the types that it knows and does not show, and does not count them. If not, the number would be
    some thousands in each session, and would say nothing. A sidechain is the work of a subagent that an old
    version wrote between the lines of the session.
44. **`Task` is also a subagent.** It is the old name of `Agent`.
45. **A checkpoint starts where the checkpoint before it ended.** So without a good
    `checkpoint_transcript_start`, its place is the first entry after the `created_at` of the checkpoint before
    it. In the real data, this place was at most 20 lines from the real start in 567 of 715 cases, and the
    own `created_at` of the checkpoint in only 132. The compact transcript always uses the time, because the
    start counts the lines of the full one.
46. **An absent part in the middle is an error, `broken`.** A text with a hole would look complete.
47. **An entry has the places of its lines, and no text.** So the index needs no raw text, and the page
    decodes only the entries that it shows.
48. **`KobaWeb.Access` keeps the origin of each request in the session cookie:** `local`, `person`, or `other`.
    Each request sets it again, and the live connection compares it with the setting. A cookie without it is
    refused. `person` needs the same signs as K17, and also a loopback peer.
49. **A refused live connection goes to Home,** because a load of the same page could repeat without end. A
    refused request gets the page with the reason and the status 403.
50. **The index has four tables:** the repositories, the sessions, the checkpoints of each session, and the
    commits. A checkpoint with two sessions has two rows. The default filters have a fifth table, with one row.
51. **Koba groups the sessions by repository and session ID.** A session that worked in two repositories is in
    the list two times, because each clone has its own checkpoints.
52. **The newest checkpoint gives the time, the tokens, and the transcript.** When it has no agent, model, or
    branch, an older one gives this value. It does not do so for the tokens, because that number would be too
    small.
53. **Koba saves a hash of the refs and of the Entire settings for each clone.** With the same hash, it does not
    look at the commits again. Without this, a read of 93 clones without a change took 13.7 s. This table
    also has the names of the repositories without Entire, but no page shows them from there.
54. **There is no hash check for a clone with a `git fetch` command or a missing object.** The command depends on
    the remotes, and an object can come without a new ref.
55. **The index works behind the live Koba:** one repository and one transcript at a time, Git with `nice`, and
    each part in a process with a low priority. Koba saves each 200 checkpoints, so a restart loses little.
56. **An error in one clone does not stop the others.** Its rows stay, and the page shows the kind of the error.
    When the workspace has no folder at all, Koba removes nothing, because the disk could be absent.
57. **The kinds `missing`, `git`, and `timeout` cause a new try at each read.** Another kind stays until there is a
    new checkpoint or a new version of the rules. An old title stays when the new transcript is not readable.
58. **Koba cleans the metadata for the database:** at most 250 characters for the agent, the model, and the branch,
    and no control characters. A session ID with more than 250 bytes or with a zero byte is `broken`. A time
    that is not possible becomes the time of the ULID, or 1970.
59. **The tokens in the list are the sum of input, output, and cache.** The page says so.
60. **A click selects the full `git fetch` command.** There is no copy button, because that needs a script.
61. **The notices are closed when there is a session to show.** A commit often names a checkpoint that is not
    here, and the browser check showed that open notices push the list off a small screen.
62. **The title of a row is the link to its session.** The ID in the address is the one of the row in Koba, so
    the log of the requests has no ID of a session.
63. **An open session is one process, with the commit of its transcript as a part of its name.** A page keeps its
    transcript when a new checkpoint comes. It says so, and "Read it" opens the new one. A change below the
    reader would move the text.
64. **An unused session gives its place at once.** The limit of two is for sessions that a page shows. A third one
    gets a message and "Try again".
65. **The state of this process has its data in a function.** A test showed that the stack trace of an error can
    print the arguments, and so the full transcript. The print of a function has no value.
66. **A text on the page has at most 64 KB, also a prompt and a response.** Decision 26 has this limit for a tool
    only. One long message could otherwise block the browser.
67. **A closed call shows one line of its input,** such as the command or the file, with at most 120 characters. A
    list with only the word "Bash" does not help.
68. **The input shows as a name and a text for each field, and not as JSON.** JSON has no line breaks, so a changed
    file would be one line.
69. **The browser has at most 150 entries.** "Show earlier entries" and "Show later entries" add 50, and the same
    number goes away on the other side. The focus goes to the first new entry, because the browser check
    showed that the place on the screen can jump by some thousand pixels.
70. **A change of the filters keeps the first entry of the page.** A jump to a checkpoint also turns on the filter
    of the checkpoints, because its target would not be there.
71. **Each checkbox sends only its own change.** The browser check showed that a quick second click could take back
    the first one, when each click sent all checkboxes.
72. **"Tool calls" selects all five groups. "Calls that use Entire" adds its calls to the groups that are on.**
73. **"Expand all tool calls" does not open the subagents.** Each one is a separate read of Git.
74. **A subagent shows all its entries, 50 at a time, without the filters.** Koba reads it again for each step, and
    keeps no text of it. An `Agent` call inside a subagent shows only its input and its result.
75. **The download comes from Git, and not from the open session.** Koba reads all of it before the first byte, so
    an error gives a message and not a part of a file. It needs the memory for one transcript.
76. **The file has the name `session-<ID of the row>.jsonl`.** The title of the browser page is only "Session",
    because a browser can send its history to other devices.
77. **A ticket that Koba does not have links to the issue on GitHub,** when the clone has a GitHub remote and the
    ticket is a number. A ticket of another tracker is then a text, because Koba does not know its address.
78. **An image in the Markdown of a message goes away without a sign.** `KobaWeb.Markdown` does this on each page.
    "Image, not shown" is for the images of the transcript.
79. **The print of a session hides its title and the ID of the agent.** An error of a page puts its state in the
    log. The last message of the page is also there, and it can be the answer of a subagent. Koba cannot change
    that part, so an error at this moment is a limit.

## Limits

- Not included, phase 2: search, the session of a commit or a file, usage reports, and sessions as context
  for an agent. Phase 3: capture without Entire.
- Not included: "Share", the legacy format, and a view of images.
- Koba does not fetch, and it changes nothing in a repository. It only shows the command.
- There is no counted match with entire.com for Prompts, Runtime messages, and "Entire".
- There is no protection from a raw tunnel, such as SSH or `tailscale serve --tcp`. It adds no header, so a
  client can look like this computer. The README must say this.
- Koba does not read `.entire/settings.local.json`.
- The compact transcript does not say who wrote a message. So a runtime message without a known tag counts as
  a prompt there.

## Criteria

```gherkin
Scenario: K26-AC1 Repositories with checkpoints
  Given one repository with checkpoints and one without a sign of Entire
  When I open Sessions
  Then I see the sessions of the first one, and nothing about the second one

Scenario: K26-AC2 The list
  Given sessions on two days in two repositories
  When I open Sessions
  Then they are grouped by day, with the newest first
  And each row has title, agent, model, time, checkpoints, tokens, and branch
  When I select one repository
  Then I see only its sessions

Scenario: K26-AC3 The title
  Given a transcript with two ai-title records, and one without such a record
  When Koba has read the titles
  Then the first session has the last ai-title, and the second one has its first prompt

Scenario: K26-AC4 Two sessions in one checkpoint
  Given a checkpoint whose metadata names two sessions in two folders
  When Koba reads it
  Then the list has both sessions, each with its own transcript

Scenario: K26-AC5 A cumulative transcript
  Given a session with three checkpoints
  When I open the session
  Then each prompt is there one time, and three checkpoints are marked

Scenario: K26-AC6 A split transcript
  Given a transcript in three parts, and the first part has no newline at its end
  When I open the session and download it
  Then no line is lost or joined to another line

Scenario: K26-AC7 A missing prompt file
  Given a checkpoint without prompt.txt
  When I open its session
  Then the title and the prompts come from the transcript, without an error

Scenario: K26-AC8 A subagent
  Given an Agent call with a file in the tasks folder
  When I open the subagent
  Then I see its entries at the position of the call
  Given an Agent call without such a file
  Then the page says that its transcript is not in the checkpoint

Scenario: K26-AC9 A trailer without a ref
  Given a commit that names a checkpoint without a local ref
  When I open Sessions
  Then the checkpoint has the text "not on this computer", and there is no error

Scenario: K26-AC10 Letter case and v1
  Given a trailer whose ID has another letter case than the ref, and a shard with the name v1
  When Koba reads the repository
  Then the commit has its checkpoint, and the v1 shard is read as a normal shard

Scenario: K26-AC11 The legacy branch
  Given a repository with the branch entire/checkpoints/v1, local or remote
  When I open Sessions
  Then the page says that this old format is not supported

Scenario: K26-AC12 Unknown and broken data
  Given a transcript with an unknown record type, an unknown field, and a broken JSON line
  When I open the session
  Then all other entries are there, and the page shows the number of lines left out
  And the log has no text of these lines

Scenario: K26-AC13 Hostile text
  Given a prompt, a response, a title, a tool result, a branch, and a file name with a script, an event handler, a remote image, and a javascript link
  When I open the list and the session
  Then the page has no such element, and the browser sends no request to another server

Scenario: K26-AC14 The counts
  Given a synthetic transcript with a known number of each kind
  When I open the session
  Then each filter shows its number, as the rules in Decisions say
  And the groups of the tool calls add up to the count of the tool calls

Scenario: K26-AC15 The filters
  Given a session that I open for the first time
  Then the default filters are on
  When I change them, press "Save as default", and open another session
  Then this session has my selection

Scenario: K26-AC16 Entries and tool calls
  Given a session with prompts, thinking, responses, and tool calls
  When I turn all filters on
  Then the entries are in the order of the transcript, and the tool calls are closed
  When I open one call
  Then I see its input and its result
  When I press "Expand all tool calls"
  Then the calls are open, also the ones that load later

Scenario: K26-AC17 Jump to a checkpoint
  Given a long session
  When I select a checkpoint in "Jump to"
  Then the page shows its position, with its commit and changed files

Scenario: K26-AC18 Tickets
  Given a commit of a session with "Refs #7"
  When I open the session
  Then it links to ticket 7 in Koba, or in the tracker when Koba does not have it

Scenario: K26-AC19 Another device
  Given the default setting
  When a request comes through tailscale serve, also with the name of a person, or from another address, or with another host
  Then the list, the session, and the download are refused
  And a live connection with the session cookie of this request is also refused

Scenario: K26-AC20 The setting
  Given the setting person
  When a person that Tailscale names opens a session
  Then the page opens
  And a device without the name of a person is refused

Scenario: K26-AC21 A read changes nothing
  Given a repository with branches, tags, remotes, and checkpoint refs
  When Koba makes the index, opens a session, and downloads it
  Then all refs and all object files are the same as before

Scenario: K26-AC22 No network
  Given a partial clone that misses a transcript object
  When I open the session
  Then the page says that the object is not on this computer, and Git fetches nothing

Scenario: K26-AC23 Refs only on the server
  Given a clone with Entire settings and no local checkpoint ref
  When I open Sessions
  Then I see a git fetch command to copy, and Koba does not run it
  Given settings with shell signs in the name of the checkpoint repository
  Then the page shows no command

Scenario: K26-AC24 The database
  Given a transcript with a unique word in a response, in thinking, and in a tool result
  When Koba has made the index and I opened the session
  Then no table has this word

Scenario: K26-AC25 The cache
  Given an index that is complete
  When Koba reads again without a new checkpoint
  Then it reads no transcript
  When one session gets a new checkpoint
  Then Koba reads only the transcript of this session

Scenario: K26-AC26 Speed
  Given 1,000 synthetic checkpoints and a synthetic session of 60 MB
  When the times are measured
  Then each one is in its limit, and the evidence has the numbers

Scenario: K26-AC27 A real browser
  Given a computer with the network off
  When the owner opens a real session
  Then the page works, also at a width of 375 pixels and with the keyboard only
```

## Proof

The tests have the identifiers in their names. The reader of the Git data has tests for its part of
K26-AC1, AC4, AC9 to AC11, and AC21 to AC23. The reader of the transcript has tests for its part of AC3, AC5 to
AC8, AC12, AC14, and AC16, and the access check for AC19 and AC20. The index and the list have tests for AC1 to
AC4, AC9, AC11, AC13, AC19, and AC21 to AC25. The page of one session has tests for AC5, AC8, AC12 to AC19, AC22, and AC24, and the
download for AC6, AC19, and AC21. The evidence has the times for AC26.

The owner proves K26-AC27. The evidence has the result in words, and screenshots with synthetic data only.
