# K13: Each repository defines its checks, and Koba shows their code

Issue: #24. Release: `v0.9.0`. State: built. The owner asked for this on 2026-12-26.

## Goal

A repository says how to check it, so nobody repeats that in `koba.json`. The owner sees
every task of every repository and the code of each step. Nothing is a black box.

## The contract of a repository

```toml
[tasks.checks]
description = "Run every check of this repository"
run = ["mise run checks:setup", "mise run checks:format", "mise run checks:test"]

[tasks."checks:setup"]
description = "Get the packages"
run = "mix deps.get"
```

1. `mise run checks` runs all steps in order, for a person, an agent, and CI.
2. Each step is a task `checks:<step>` with a description. It changes no file that Git has.
3. `checks:setup` prepares a new copy. When it fails, Koba skips the other steps.
4. A step that needs a service starts it by itself.

## Decisions

1. **Koba runs the steps one by one,** in the order of `checks`. A failed step does not stop
   the next one, so one run shows all problems.
2. **A repository without the contract** uses `verify:quick`, and then `verify`.
3. **A result keeps the code that ran,** its output, and its time.
4. **The page Repository tasks shows the default branch** as the last fetch of each clone has
   it. Koba reads it with `git archive` into a temporary folder. It runs no task there, and it
   does not touch the clone.
5. **Koba shows its own steps too:** the query, the commands, and the prompt.

## Criteria

```gherkin
Scenario: K13-AC1 The repository defines its checks
  Given a repository with "checks", "checks:setup", "checks:one", and "checks:two"
  And "checks:one" fails
  When a review runs without "checks" in koba.json
  Then "checks:two" also runs, and each step has its state, code, output, and time
```

```gherkin
Scenario: K13-AC2 A failed setup
  When "checks:setup" fails
  Then the other steps are "skipped"
```

```gherkin
Scenario: K13-AC3 All tasks of all repositories
  Given two repositories with mise tasks
  When I open Repository tasks
  Then I see each task with its description and its code
  And I can search by the name of a repository, a task, or a part of the code
```

```gherkin
Scenario: K13-AC4 The step that runs now
  Given a project whose second of three steps runs
  Then the page of the task shows the name of that step, and "2 of 3"
```

```gherkin
Scenario: K13-AC5 The code of Koba's own steps
  When I open a review
  Then I see the query, the commands, and the prompt that it uses
```
