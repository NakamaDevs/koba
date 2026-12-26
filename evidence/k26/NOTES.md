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
