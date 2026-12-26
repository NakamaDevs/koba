# Evidence for K19: instructions in the files of a repository

Date: 2026-12-26. The code of this change, on macOS and in Chrome. The server had its own port and
its own database, with repositories that are not real.

- The Steps page showed step 7 with the text of the owner, then `.koba/steps/07.md`, and then
  `apps/web/.koba/steps/07.md` with "only for apps/web". The text of the owner had the words "only
  in Koba".
- A save changed the text in Koba, and the texts of the files stayed.
- A step with "Skip this step." in the file of the repository had a line through its name. A step
  that only one part skips did not.
- A file of 4,001 bytes gave an error with its path and the limit. A repository without a clone
  gave a note.
- The browser console had no error.
- The tests use real Git repositories and a program with the name `claude`. They read the prompt
  and the message that this program gets.

Not tested: a real agent with these files, and an agent on another computer.
