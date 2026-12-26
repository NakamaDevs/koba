# K7: One file describes the workspace

Issues: #7, #10. Release: `v0.4.0`. State: built. The owner asked for this on 2026-12-24.

## Goal

Koba knows where the tickets of each repository are: GitHub issues, one or more
Linear projects, or both. It also knows which repositories work together. A
versioned file in the root repository of the workspace holds this.

## The file

`koba.json` in the workspace folder, or the path in `KOBA_CONFIG`:

```json
{
  "schema_version": 1,
  "github_owners": ["example"],
  "linear": {
    "workspace": "example",
    "teams": ["APP"],
    "tickets": "all",
    "statuses": {"Ready for QA": "Manual testing"}
  },
  "flow": {"branches": ["dev", "main"], "production_tag": "v*"},
  "skip_folders": ["archive"],
  "repositories": [
    {
      "repository": "example/app",
      "path": "app",
      "github_issues": false,
      "linear_projects": [{"id": "the UUID of the project", "name": "App"}],
      "submodules": ["example/library"],
      "related": [{"repository": "example/server", "why": "The app calls its API"}]
    }
  ]
}
```

## Decisions

1. **JSON.** A command writes the file and a person corrects it. Elixir needs no
   new dependency to read it.
2. **A Linear project has its ID,** because a name or a team can change.
3. **`mix koba.setup` never changes a value that is in the file,** except
   `submodules`, which Git knows. It adds what is missing and prints what it
   could not find. `--dry-run` writes nothing.
4. **A file with an error does not stop Koba.** The last good file stays in use,
   and the page shows the error.
5. **A repository that is not in the file works as before:** Koba reads its
   GitHub issues.
6. **A Linear project can belong to more than one repository.** Each of its
   issues goes to the repositories that have local work for it or a linked pull
   request. With none of these, it goes to the first repository in the file
   that has the project.
7. **An issue that moved to another team keeps its old numbers,** so a branch
   with the old number still matches.
8. **A Linear status gets its meaning from the file, then from the same name on
   the GitHub board, then from its Linear type.**
9. **The API key comes from `LINEAR_API_KEY_<WORKSPACE>`, then
   `LINEAR_API_KEY`.** Koba sends only read queries.
10. **`linear.tickets` is `"all"` or `"active"`.** Active means the current cycle and
    the tickets that somebody started (K8).
11. **A ticket number in a branch or a folder is sufficient.** Koba reads that issue
    also when no repository in the file has its project (K8).
12. **`flow` is optional,** for the workspace or for one repository (K11).
13. **The Map shows only repositories with a relation:** a submodule, a relation
    from the file, or a shared Linear project.
14. **A repository can have its own default branch, branch names, worktree folder, and statuses,**
    and a command shows and corrects them (K22).

`since` for a Linear issue is the date when its work started, or its creation
date. Linear does not give the date of the last status change in the same read.

## Criteria

```gherkin
Scenario: K7-AC1 Tickets of both trackers are on one page
  Given a repository has GitHub issues and another has two Linear projects
  When I open Tickets
  Then I see the issues of all of them, each with its own number, "#7" or "APP-7"
```

```gherkin
Scenario: K7-AC2 Local work matches a Linear issue
  Given a branch has the name "feature/app-7-example"
  When Koba reads the disk
  Then the issue APP-7 shows the commits of this branch
  And an issue that had the number APP-7 before also shows them
```

```gherkin
Scenario: K7-AC3 The setup keeps what the owner wrote
  Given koba.json has a relation that the owner wrote
  When I run "mix koba.setup" again
  Then the relation is still there, and new repositories are added
```

```gherkin
Scenario: K7-AC4 A file with an error is visible
  Given koba.json is not valid
  When Koba reads it
  Then the last good configuration stays, and the page shows the error
```

```gherkin
Scenario: K7-AC5 See the repositories that work together
  Given two repositories have a relation and one repository has a submodule
  When I open Map
  Then I see both groups, the reason of each relation, and the open tickets
```

```gherkin
Scenario: K7-AC6 No Linear key
  Given a repository has a Linear project and there is no key
  Then its GitHub issues still load, and the page says that the key is missing
```

The criteria of [K8](k8-active-tickets.md) and [K9](k9-token-without-boards.md) were here
before.

## Proof

| Criterion | Level |
|---|---|
| AC1, AC4, AC5, AC6 | Unit and LiveView test, and a run in a real browser |
| AC2 | Integration with real Git repositories in a temporary folder |
| AC3 | Unit, and a second setup of a real workspace after corrections by hand |
