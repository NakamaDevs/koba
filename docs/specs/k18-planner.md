# K18: Plan backlog items from a prompt

Issue: #28. Release: `v0.14.0`. State: built. The owner asked for this on 2026-12-26.

## Goal

At the top of a repository I write an idea. Koba makes backlog items from it, each with a spec and
a plan. I correct them, and then they are tickets that are ready to start.

## Decisions

1. **The Plan page has the prompt** since [K25](k25-plan-page.md). Before, the page of the tickets had
   it. With more than one repository, I select one.
2. **The model only reads.** It gets the clone of the repository, the open tickets, and the
   prompt. It has the tools to read and to search files, and no other tool. It gives 1 to 10
   items, and says which open ticket already covers a part of the idea. The model can run in a Rex
   session since [K20](k20-models-in-rex.md).
3. **An item is a draft in Koba** until I press a button. It has a title, a spec with criteria that a
   test can check, and a plan with small steps. I can change each text, leave an item out, or ask
   for a change of all drafts in words. Since [K24](k24-planner-rules.md), the planner uses the
   spec and plan files of the repository, and a draft shows its parts.
4. **A ticket goes to the tracker of the repository**, a Linear project or GitHub issues. When there
   is more than one, I select it. I add an item to Backlog, or directly to Todo, and I can
   move it from Backlog to Todo later.
5. **Backlog and Todo.** In Linear they are the first states of the types `backlog` and `unstarted`.
   In GitHub, the board of the repository gives the status. A board without a "Backlog" status
   gets the ticket with no status. Without a board, the ticket is only open.
6. **Koba makes each ticket one time.** A request that writes has no second try. When the answer is
   lost, the item says so, and I look in the tracker first.
7. **Only the owner writes to a tracker**, with the same rule as the start of an agent (K17). Koba
   never makes a ticket by itself.

## Limits

- The model reads the clone on this computer, also when it is not on the newest commit.
- The program of the model can read other files of this computer. Koba closes the usual places of
  keys and private data, and the model has no tool that sends data. Read a draft before you add
  it to a public tracker.
- A Linear key or a GitHub token without the right to write gives an error on the item.

## Criteria

```gherkin
Scenario: K18-AC1 Drafts
  When I write a prompt for a repository
  Then I see drafts with a title, a spec, and a plan, and no tracker has a new ticket

Scenario: K18-AC2 Corrections
  Given drafts
  When I change a text, leave one out, or ask for a change
  Then the drafts have the change

Scenario: K18-AC3 A ticket in Linear
  When I add a draft to Backlog
  Then the project has one issue in Backlog, with the spec and the plan
  When I move it to Todo
  Then the issue is in Todo

Scenario: K18-AC4 A ticket in GitHub
  When I add a draft to Todo
  Then the repository has one issue, and its board shows Todo

Scenario: K18-AC5 An error
  When the tracker refuses the ticket
  Then the item is still a draft, with the reason

Scenario: K18-AC6 Another device
  Given a request without the name of a person
  Then Koba starts no plan and makes no ticket
```
