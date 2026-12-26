# K22: Detect and correct the configuration of each repository

Issue: #8. Release: not released. State: built, not released. The owner accepted the decisions 1 to 5
on 2026-12-26, and also that an agent proposes a correction and only the owner accepts it.

## Goal

A command looks at one repository and says: this is what I found, is it right? The owner accepts
it, corrects it by hand, or asks an agent to correct it in plain words.

```sh
mix koba.setup --repository example/app --dry-run
mix koba.setup --repository example/app
```

## Decisions

1. **One command, six values.** It shows the tracker, the project, the default branch, the branch
   names, the worktree folder, and what each status means. Each value has its source.
   `mix koba.setup` without a repository works as before (K7).
2. **The order of the sources.** A value of `koba.json` always wins. Then come the paths that the
   owner added, `.nakama/repository.toml`, and `.branch-policy`. Then come Git, GitHub, and Linear.
   When a value of `koba.json` is different from what Koba found, the command shows both.
3. **Only `yes` writes, and only to `koba.json`.** The command shows the difference before it asks.
   It never writes to the repository, to GitHub, or to Linear. When `koba.json` changed after the
   command read it, the command writes nothing.
4. **New optional fields for a repository.** A file without them stays valid.

   ```json
   {
     "repository": "example/app",
     "default_branch": "dev",
     "branch_names": "{type}/{ticket}-{title}",
     "worktrees": ".worktrees",
     "statuses": {"Ready for QA": "Manual testing"},
     "sources": ["docs/delivery.toml"]
   }
   ```

5. **An agent proposes, the owner accepts.** The model has only tools to read files, as in
   [K18](k18-planner.md). It gives a list of corrections. Koba checks each one with the same rules
   as a correction by hand, shows the result, and asks. One bad correction refuses all of them.

### Small decisions

6. **Words at the prompt, not options of the command.** `yes`, `no`, `change FIELD VALUE`,
   `path FILE`, and `ask WORDS`. A person sees the result of each one before the next. Enter, or
   the end of the input, is `no`, so an accident writes nothing.
7. **`change FIELD found` removes the value of the owner.** Koba then uses what it finds.
8. **`yes` saves a found value only when it changes what Koba does.** The default branch that Git
   gives is not saved, because the server can change it. The names that Koba uses by itself are
   also not saved.
9. **Koba uses each value.** A new worktree of an agent (K17) gets its folder, its branch name, and
   its first commit from them. The default branch is also the base for the local work, the
   clean-up, the tasks (K13), and the instruction files (K19). A `flow` (K11) still wins for the
   stages. Without this decision, a correction has no effect.
10. **A branch name must have `{ticket}`,** and Koba must find the number in it again. If not, the
    local work of a ticket is lost. The other parts are `{type}`, for example `feat`, and `{title}`.
11. **The most frequent form wins** for the branch names and for the worktree folder. The source says
    how many branches or worktrees have it. A prefix that is not a type of Koba stays as it is.
12. **A worktree folder is relative to the clone.** It can start with `../` one time, because a folder
    beside the clone is usual.
13. **`statuses` of a repository is for its GitHub board and its Linear issues.** It wins over
    `linear.statuses`, which stays for all repositories. The command does not guess a meaning: it
    shows each status that Koba does not know.
14. **An added path is a file in the repository,** also after a link. Koba reads at most 100 KB, and
    only these keys, in TOML, YAML, JSON, or a file with `KEY=value`:
    `team`, `project`, `project_id`, `default_branch`, `branch_names`, and `worktrees`. It also knows
    `linear_team`, `LINEAR_TEAM_KEY`, `LINEAR_PROJECT_NAME`, and `linear_project_id`. No other text of
    the file is shown.
15. **The agent runs headless,** also when the default place is Rex (K20). The command must work
    without the database of Koba, which has this setting.
16. **The model can select a Linear project only from the list that Linear gave.** An ID that it
    makes up is refused.

## Limits

- An older Koba refuses a `koba.json` with a new field, and keeps the last good file. Update Koba
  before you save one.
- There is no page for this. The issue asks for a command.
- Without a Linear key, Koba shows the project that a file names, but it cannot use it. A `yes` then
  saves GitHub issues as the tracker. Set the key first, or use `change tracker found` later.
- Koba reads the files as they are in the clone, also when they are not pushed.
- The reviews (K12) still use the default branch of the server.
- The program of the model can read other files of this computer, with the limits of K18.
- Koba does not move a worktree or rename a branch that exists.

## Criteria

```gherkin
Scenario: K22-AC1 Six values with their sources
  Given a clone with a .nakama/repository.toml, branches, and a worktree
  When I run the command for this repository
  Then I see the six values, each with its source
  And a value that Koba did not find says so

Scenario: K22-AC2 The value of the owner stays
  Given koba.json has a default branch and a project for the repository
  When I run the command and answer yes
  Then both values are the same, and the command showed what it found

Scenario: K22-AC3 A correction by hand
  When I change the default branch, the branch names, the worktree folder, and a status
  Then koba.json has them after yes
  And a new agent, the local work, and the tickets use them

Scenario: K22-AC4 A path of the owner
  When I add a file of the repository
  Then its values win over the files that Koba knows, and koba.json keeps the path
  When I add a path outside the repository, or a link that goes outside
  Then Koba refuses it

Scenario: K22-AC5 A proposal changes nothing by itself
  Given a proposal of the agent
  Then I see its difference, and koba.json is the same
  When I accept it and then answer yes
  Then koba.json has it

Scenario: K22-AC6 A proposal that is wrong or refused
  When the proposal has a value that is not valid, or I refuse it
  Then the draft and koba.json are the same as before

Scenario: K22-AC7 A dry run
  When I run the command with --dry-run
  Then it asks nothing and writes nothing

Scenario: K22-AC8 The file changed
  Given another program changes koba.json while the command asks
  When I answer yes
  Then the command writes nothing, and says why
```

## Proof

| Criterion | Level |
|---|---|
| AC1, AC2, AC4 to AC8 | Tests with real Git repositories, and the command with a synthetic shell |
| AC3 | The same, and the start of an agent with a program that has the name `claude` |
| AC1, AC7 | A dry run with a real public repository, in `evidence/k22/` |
