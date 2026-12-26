# Evidence for K25: a Plan page in the top menu

Date: 2026-12-26. The code of this change, on macOS, with Chromium through Playwright. The server had
its own port, its own database, and two repositories that are not real. A program with the name
`claude` gave the answers. The pictures show only this synthetic data.

## The pages

- **The menu.** "Plan" is directly after "Tickets", and it opens `/plan`. At 375 pixels, the menu
  scrolls to the side, as before, and a click on "Plan" works.
- **Width.** The Plan page with and without a selection, and the Tickets page, have no horizontal
  scroll of the page at 375 and at 1280 pixels, in light and in dark mode. A long name of a repository
  goes to the next line.
- **No selection.** The form had both repositories, and its value was empty. With the keyboard only, an
  idea without a repository gave "Select the repository first". The text stayed, and no model started.
- **An idea.** With a selected repository, one model started, and two drafts came on the page. The text
  field was then empty.
- **All plans.** Each plan had the name of its repository. The button "Start" of a ticket opened the form
  for an agent. No agent started.
- **From the tickets.** The Tickets page had no planner. "Plan new work" opened
  `/plan?repos=example%2Fweb` with this repository in the form.
- **No clone.** The page said that Koba found no clone, and it had no form. The plans stayed.
- No page loaded anything from another server, and the console had no error.

| Picture | What it shows |
|---|---|
| [plan-1280-light](plan-1280-light.png), [plan-375-dark](plan-375-dark.png) | All repositories |
| [selected-1280-dark](selected-1280-dark.png), [selected-375-light](selected-375-light.png) | One selected repository |
| [tickets-1280-dark](tickets-1280-dark.png), [tickets-375-light](tickets-375-light.png) | The link on the Tickets page |
| [no-repository-1280-light](no-repository-1280-light.png) | An idea without a repository |
| [no-clones-375-dark](no-clones-375-dark.png) | No clone on this computer |

Not tested: a real run of the model, and a draft in a real tracker. This change does not touch them.
