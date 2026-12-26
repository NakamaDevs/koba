# Evidence for K21: the question of an agent

Date: 2026-12-26. The code of this change, Claude Code, Rex, and Chromium 139 through Playwright, on
macOS. The server had its own port, its own database, and tickets that are not real. The pictures
show only this synthetic data.

## The page

- **Width.** The ticket, Home, the Agents page, and the tickets have no horizontal scroll of the page
  at 375 and at 1280 pixels, in light and in dark mode. A long line of code scrolls in its own box.
- **Requests.** No page loaded anything from another server, and the console had no error.
- **Keyboard only.** With Tab and Enter: an answer, "Context", and "Other answer" with a text.
- **Focus.** After an answer, the focus is on "The agent works. You have nothing to do." After a
  selection with two questions, it stays on the button.
  The first look found that the browser dropped the focus, because a later change moved the card. The
  answer now changes the page and the focus together.
- **The button** is off and says "Sending…" until Koba has the result.
- **A text in "Other answer" stays** when another page selects an answer, and the part stays open.
- **Names for a screen reader**, from the accessibility tree: a region "Your decision is needed", a
  region with the name of each question, a list "Answers", and a button with the name of each
  answer. The result is the description of its button. No screen reader program was used.

| Picture | What it shows |
|---|---|
| [one-1280-light](one-1280-light.png), [one-1280-dark](one-1280-dark.png) | One question |
| [one-375-light](one-375-light.png), [one-375-dark](one-375-dark.png) | The same on a phone |
| [two-selected-375-light](two-selected-375-light.png) | Two questions, one selected answer, and the open context |
| [answered-375-light](answered-375-light.png) | The state and the line after the answer |
| [home-375-light](home-375-light.png), [tickets-1280-dark](tickets-1280-dark.png) | The lists |

## Real agents

- **Headless**, with Haiku in a synthetic repository: the agent wrote the file, called `ask`, and
  stopped after 13 seconds. One click sent "CSV", and the same conversation ended with "The export of
  README.md uses CSV." The fact had the commit that the server also has.
- **Rex**, in a session on this computer: the question after 11 seconds, one click, and "The weekly
  report uses CSV." in the same conversation.
- **The question about trust.** For a new repository, Rex showed the question of Claude Code. The
  ticket had it in the same callout with the terminal. Nobody answered it, and the session was
  closed.
- **A defect that only the real program showed.** A click less than one second after the question
  started the next program before the first one ended, and the first one wrote its old message
  back. Koba now waits for its end. A test and a second real turn confirm it.
- **An agent whose worktree is gone** did not get the answer, and the question was open again.

The browser check and the real turns were before two last changes: the review corrections (the focus
when another page was first, an old error that goes away, and a shorter line of an answer) and the
rebase on 0.16.1. After them, only the automated checks ran again.

**Before the release of 0.17.0**, on the server of the owner with the final code: a real agent in Rex
asked a test question. The callout came 4.5 seconds after the message. One click closed it in 0.8
seconds, the agent repeated the answer, and the line of the answer stayed on the page.

Not tested with the real programs: a Rex server that does not answer, a restart of Koba, and an agent
on another computer. The tests prove these with programs that have the names `claude` and `rex`.

## The shorter callout, after 0.17.0

The four pictures of one question and the one of two questions show the new look (decisions 18 to 21
of the spec). The other pictures and the parts above are from 0.17.0. The same synthetic data and
browser gave these results:

- No horizontal scroll at 375 and at 1280 pixels, in light and in dark mode, and no error in the
  console.
- With the keyboard only: a selection keeps the focus on its box, and an answer moves it to the
  state of the agent.
- The box turns pale and shows a moving circle until Koba has the result. A second Enter in this
  time does nothing.
- After an error, the box still has its name, its result, and the focus.
- The accessibility tree has a button with the name of each answer, and its result as the
  description.

The way to the agent did not change, so no real agent ran again.
