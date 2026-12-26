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
