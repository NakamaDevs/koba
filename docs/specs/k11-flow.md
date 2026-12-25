# K11: Follow work from an integration branch to production

Issue: #13. Releases: `v0.7.0` to `v0.7.2`. State: built. The owner asked for this on
2026-12-25.

## Goal

In some workspaces, a pull request goes to an integration branch, then to a
development branch, then to main. A tag marks production. Koba shows how far the
work of a ticket is, and the steps and the clean-up use it.

## The file

`flow` in `koba.json` is for all repositories. A repository can have its own, and
that one replaces all of the first one.

```json
{
  "flow": {
    "branches": ["integration/*", "dev", "main"],
    "production_tag": "prod-*"
  }
}
```

The last branch is the main branch. `production_tag` is optional. Without a `flow`,
a repository has one stage, its default branch, and works as before.

## Decisions

1. **Koba follows the pull requests.** A merged pull request is on its target branch.
   When a later pull request takes that target branch, or the same source branch, to
   a next stage, the work is there too. This also works for a squash merge, which
   Git cannot follow.
2. **Git also answers.** When the merge commit is in a stage branch or in a
   production tag of the clone, the work is there. Only Git knows production.
3. **A ticket is as far as its slowest merged pull request,** in all repositories. A
   pull request that is at the last stage of its repository does not hold it back.
4. **With no merged pull request, the commits that name the ticket decide,** as before.
5. **The steps:** before main is step 12, on main is step 13, and production is step
   19, because a person must still accept and report it. A board status that names a
   step stays the first source (K4), and the page shows the stage next to it.
6. **Local commits are not work to do when a merged pull request has them,** or when a
   stage has them.
7. **"Safe to clean" needs a branch with a fixed name,** such as `dev` or `main`, or a
   production tag. An integration branch is not sufficient, because it can go away
   without a merge.
   Git must show each part of the way there. The names of branches are not a proof.
8. **A stage that the clone does not have is not in the flow of that repository.**
9. **Git overrules a name.** A force-update can remove merged work from a branch.
   When the clone got the branch after the merge, and the merge commit is not there,
   the work is "no longer on dev". A later pull request that does not have the work
   does not move it.
10. **Koba does not fetch.** The page says when the clone last did.

## Limits

- A revert does not move work back.
- After a force-update that keeps the work with new commits, the page also says "no
  longer on dev".
- Pull requests go back 90 days (K10). For older work, only commits that name the
  ticket count.
- A pull request can show an earlier stage than the real one, when its work went on
  from a branch with a different name and a squash merge.
- Koba does not read steps from a file of another tool. Git and GitHub have what the
  stages need.

## Acceptance

```gherkin
Scenario: K11-AC1 Follow work through a squash merge
  Given a pull request of APP-7 was merged into "integration/app-1"
  And "integration/app-1" was later merged into "dev" with a squash
  When I open the ticket APP-7
  Then its pull request is "on dev", and the step is 12
```

```gherkin
Scenario: K11-AC2 A production tag has the merge commit
  Given the merge commit of the pull request is in the tag "prod-1"
  Then the ticket is "in production", and the step is 19
```

```gherkin
Scenario: K11-AC3 The slowest part decides
  Given one pull request is in production, and one is only on "dev"
  Then the ticket is "on dev"
```

```gherkin
Scenario: K11-AC4 Later work on the integration branch does not count
  Given a pull request was merged into "integration/app-1"
  And the last merge of that branch into "dev" was before it
  Then the ticket is on "integration/app-1", and not on "dev"
```

```gherkin
Scenario: K11-AC5 Clean up a branch after a squash merge
  Given a closed ticket has a local branch with two commits
  And its pull request has these commits, and is on "dev"
  Then the branch is "safe to clean"
```

```gherkin
Scenario: K11-AC6 Protect work that is only on an integration branch
  Given the pull request is only on "integration/app-1"
  Then the branch is "check first"
```

```gherkin
Scenario: K11-AC8 A force-update removes merged work
  Given a pull request was merged into "dev"
  And a later force-update of "dev" removed it
  Then the page shows "no longer on dev"
```

```gherkin
Scenario: K11-AC9 The clean-up does not trust a name
  Given the names of the branches say that the work is on "dev"
  And Git in the clone does not show it
  Then the branch is "check first"
```

```gherkin
Scenario: K11-AC7 A repository without a flow
  Then its steps and its clean-up are as before
```

## Proof

| Criterion | Level |
|---|---|
| AC1, AC3, AC4 | Unit with synthetic pull requests, and the ticket page |
| AC2, AC5, AC6, AC8, AC9 | Integration with real Git repositories in a temporary folder |
| AC7 | The tests of K4, K5, and K10 |
