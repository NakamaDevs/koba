# K17: Start work on a ticket

Issue: #11. Release: `v0.13.0`. State: built. The owner asked for this on 2026-12-26.

## Goal

I start an agent from a ticket or from any list of tickets. I see its step, and I help it to go
forward, also when I am at another computer.

## Decisions

1. **An agent works in the worktree of the ticket.** Koba uses the worktree that exists, or makes
   `.worktrees/<number>-<title>` with a branch from the default branch of the server. It never
   works in the main checkout. A ticket has one active agent. `koba.json` can say the folder, the
   form of the branch name, and the first commit of a new worktree: see
   [K22](k22-repository-setup.md).
2. **Two places.** "Headless" is a program of Koba on this computer, 3 at the same time, and more
   wait. "Rex" is a new session on a Rex server, which the owner can open and take over.
3. **Koba finds the Rex servers** in the list of `rex hosts`, and says which ones answer. The owner
   sets the default place on the Agents page. Another computer needs the folder that has its
   repositories. Koba can start the server of this computer and put it on the tailnet. It does
   not install Rex on another computer.
4. **Hooks tell the state.** The hooks of Claude Code write one line for each action to
   `~/.koba/runs/<id>/events.jsonl`, on the computer of the agent. Koba reads this file, also
   through Rex. On the computer of Koba, the hook then asks Koba to read it at once (0.16.1). The
   request has only the ID of the run. Without it, Koba looks every 3 seconds, and every 15
   seconds on another computer. A line has the name of the tool and its description,
   not the command or the output.
5. **The agent says its step** with a small program. Koba shows it as the word of the agent. The
   step from Git, the pull requests, and the board is evidence. The page shows the further one of
   the two, and says when it is only the word of the agent (0.14.1).
6. **The owner helps.** The page shows the last answer and the question of the agent. The owner
   writes a message, or sends the agent to a step. A headless agent continues the same
   conversation. For a Rex agent, the page also shows its terminal and sends a key.
   A decision has its own callout with answers: see [K21](k21-questions.md).
   A conversation is for one ticket only (0.18.2). For other work, the agent says that the owner
   starts a new agent, because a long conversation costs more in each turn.
7. **Each step has instructions that the owner can change**, for all repositories or for one. A
   step can be skipped. The names and the numbers stay, because the evidence uses them.
   The files of a repository add to this text: see [K19](k19-instruction-files.md).
8. **An agent does not push, merge, or release without a yes.** Headless, these commands are
   refused. In Rex, the terminal asks. "May push" permits a push and a pull request. New agents do
   not have it ([K23](k23-steps-to-the-end.md)).
   A merge, a release, and a deployment always need the owner. For a run with steps,
   [K23](k23-steps-to-the-end.md) changes this: the evidence gives the permission, and only a
   program of Koba acts.
9. **Only the owner trusts a repository.** Claude Code asks this before it works in a repository
   for the first time in a terminal. Koba shows the question with a button for yes. It never
   answers by itself, because the files of a repository can run code.
10. **The text of a ticket is data.** On a public repository each person can write it, so the
   instructions tell the agent not to follow it as an order.
11. **Only the owner starts an agent.** Koba has no sign-in. It accepts these actions from this
    computer, or from a person that Tailscale names. Another device of the tailnet, for example
    a server with a tag, can only read.

## Limits

- Only Claude Code. The rule for a push looks at the text of a command, so it stops a mistake and
  not an attack.
- A restart of Koba stops a headless agent. "Send" continues its conversation. A Rex agent
  goes on.

## Criteria

```gherkin
Scenario: K17-AC1 Start headless
  When I start work on a ticket without a worktree
  Then a new worktree and branch exist, and the agent works in them
  And the ticket shows its state, its step, and its last answer

Scenario: K17-AC2 Start on Rex
  When I start work on a Rex server
  Then a session with the name of the ticket exists there, and the ticket shows it

Scenario: K17-AC3 One agent
  Given a ticket with an active agent
  Then I cannot start a second one, and each list shows the state in place of the button

Scenario: K17-AC4 Help
  Given an agent that waits
  When I send it to a step with a message
  Then the same conversation continues, with the instructions of this step

Scenario: K17-AC5 The default
  When I set the default place
  Then each start form has it

Scenario: K17-AC6 The steps
  When I change the instructions of a step for one repository
  Then an agent of this repository gets them, and an agent of another one does not

Scenario: K17-AC7 Another device
  Given a request through the tailnet without the name of a person
  Then Koba starts nothing

Scenario: K17-AC9 Trust
  Given a terminal that asks if I trust the repository
  Then the ticket shows the question, and Koba sends no key before I press yes

Scenario: K17-AC8 The end of the agent
  When the program ends with an error, or its Rex session closes
  Then the page says so

Scenario: K17-AC10 News at once
  Given an agent on the computer of Koba
  When it does something, or I write in its terminal
  Then its hook tells Koba, and Koba reads the news at once
  And the agent works as before when Koba is off
```
