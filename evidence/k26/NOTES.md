# K26: evidence

## The reader of the Git data, 2026-12-26

Koba read one real clone. These are only counts and times:

| What | Result |
|---|---|
| Refs, commits, and settings of a clone with 814 checkpoints | 192 ms |
| Metadata of the 814 checkpoints, 50 sessions | 149 ms, no problem |
| One list of files | 21 ms |
| 40 transcripts, the largest with 9 MB | 289 ms |
| A clone without a sign of Entire | 104 ms |

- All refs were the same before and after the read.
- The two tests of K26-AC22 fail when `protocol.allow=never` and `GIT_NO_LAZY_FETCH` are absent. So they
  prove that these options stop the network.
- The limits of decision 17 are not measured yet. They need the index and the pages.

## The reader of the transcript, 2026-12-26

Koba read the newest transcript of each session in the same clone. A separate script counted the records in
another way, and gave the same numbers for prompts, tool calls, subagents, and responses with a text.

| What | Result |
|---|---|
| Sessions, all with a title | 50 |
| Prompts, also those during work | 600 |
| Responses, and the intermediate steps in them | 13,667 and 8,644 |
| Tool calls, and subagents | 13,545 and 132 |
| Lines left out | 0 |
| The largest transcript, 60 MB, from Git to entries | 0.9 s |
| All 50 transcripts | 7.4 s |

## The index and the list, 2026-12-26

Koba made the index in a test database, with Git behind `nice` and a low priority. These are only counts and
times:

| What | Limit | Result |
|---|---|---|
| First index of 1,000 synthetic checkpoints, without titles | 10 s | 0.9 s |
| Next read of them without a change | 1 s | 56 ms |
| First index of 93 real clones, one with 814 checkpoints | none | 14.2 s |
| Next read of the 93 clones without a change | none | 2.9 s, and 13.7 s without the hash of the refs |
| Titles of the 50 real sessions, all with a title | none | 9.3 s |
| Sessions page from the index, 71 synthetic sessions | 500 ms | 9 ms on the server |

The limit of 1 s is for 1,000 checkpoints. Many clones need more time, about 30 ms for each one, in the
background.

A real browser opened the pages with synthetic data at 375 and 1280 pixels, in light and dark mode:

- No page is wider than the window, and no request went to another server. The hostile title is text.
- "Show more sessions" works with the keyboard. The selection of a repository works. The link from another page
  makes a full request.
- A request with another host gets the refused page, with the status 403.
- The first look showed that open notices push the list off the screen. They are closed now.

| Page | 375 pixels | 1280 pixels |
|---|---|---|
| Sessions | [light](sessions-375-light.png), [dark](sessions-375-dark.png) | [light](sessions-1280-light.png), [dark](sessions-1280-dark.png) |
| Refused | [light](refused-375-light.png), [dark](refused-375-dark.png) | [light](refused-1280-light.png), [dark](refused-1280-dark.png) |

## The page of one session and the download, 2026-12-26

A synthetic session with 60 MB and 49,448 lines, on a computer that also did other work:

| What | Limit | Result |
|---|---|---|
| First entries of the session, on the server | 5 s | 0.9 s, and 1.5 s in another run |
| More entries, the end, or a jump, on the server | 500 ms | 2 to 8 ms |
| All filters with open tool calls, on the server | 500 ms | 10 ms |
| A filter, or more entries, in the browser | 500 ms | 51 to 70 ms |
| Download of the 60 MB | none | 0.3 s |
| Memory of the open session | none | 60 MB for the text, and 20 MB for the entries |

Koba also read each page of the 50 real sessions of one clone, with all tool calls open. These are only counts:

| What | Result |
|---|---|
| Entries, also the checkpoints | 30,205, all without an error |
| Slowest first read of a session | 1.1 s |
| Slowest page of 50 entries | 50 ms |
| Subagents, at most three of each session | 35 opened, and 14 are not in a checkpoint |
| Slowest answer for a subagent, in a session with many checkpoints | 3.6 s. The page does not wait for it |
| Refs before and after the read | the same |

A real browser opened a session with 2,418 synthetic entries at 375 and 1280 pixels, in light and dark mode:

- No page is wider than the window. No request went to another server, and there was no error in the console.
- The entries stay in their order when they come and go, and the browser has at most 150.
- The first look showed that the place on the screen could jump, and that a quick second click on a filter
  could take back the first one. Both are corrected (decisions 69 and 71).
- The keyboard alone opens a session and changes a filter. The full look with the keyboard is for the owner.

| Page | 375 pixels | 1280 pixels |
|---|---|---|
| Session | [light](session-375-light.png), [dark](session-375-dark.png) | [light](session-1280-light.png), [dark](session-1280-dark.png) |
| Open calls | [light](calls-375-light.png), [dark](calls-375-dark.png) | [light](calls-1280-light.png), [dark](calls-1280-dark.png) |
