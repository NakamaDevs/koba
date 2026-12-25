# K10: Each ticket shows its pull requests

Issue: #14. Release: `v0.6.0`. State: built. The owner asked for this on 2026-12-24.

## Goal

One ticket can have pull requests in two or three repositories. The ticket shows
each one with its state, so nobody must look for it on GitHub.

## Decisions

1. **Three matches.** The link in the tracker, the ticket number in the branch, and
   the ticket number in the title. For a GitHub issue, also the issues that the pull
   request closes. Letter case does not matter: `eng-7` is `ENG-7`.
2. **A Linear number matches in all repositories.** A GitHub number (`GH-7`, `#7`)
   matches in the repository of the pull request only.
3. **The states are open, draft, stuck, and merged.** A pull request that is not a
   draft is stuck when it has a conflict, a failed check, a request for changes, or
   no update for 14 days. The page says why. A draft shows the same reasons, but it
   is not stuck, because its work continues.
4. **Koba reads the open pull requests every five minutes, and the merged ones of the
   last 90 days.** After the first read, it reads only what is new.
5. **A linked pull request that Koba did not find has the text "closed or older".** The
   tracker has only its address.
6. **Merged does not mean "on main".** A pull request can go to an integration
   branch, so the page shows the target branch, and how far the work is now (K11).
7. **An error keeps the last good read of that repository.**

## Acceptance

```gherkin
Scenario: K10-AC1 One ticket, two repositories
  Given a branch "fix/app-7-example" in one repository
  And a pull request with "APP-7" in its title in another repository
  When I open the ticket APP-7
  Then I see both pull requests, each with its repository and its state
```

```gherkin
Scenario: K10-AC2 A stuck pull request says why
  Given an open pull request with a conflict and a failed check
  Then its state is "stuck", with "conflict" and "failed check"
```

```gherkin
Scenario: K10-AC3 The same number in two repositories
  Given issue 7 in two repositories, and a branch "GH-7" in the first
  Then only the ticket of the first repository shows the pull request
```

```gherkin
Scenario: K10-AC4 A merged pull request stays
  Given a pull request was open at the last read, and is merged now
  Then the ticket shows it one time, as merged
```

```gherkin
Scenario: K10-AC5 An error of GitHub
  When a read fails
  Then the last pull requests of that repository stay
```
