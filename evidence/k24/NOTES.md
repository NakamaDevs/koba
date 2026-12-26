# Evidence for K24: the planner uses the spec and plan files

Date: 2026-12-26. The code of this change, on macOS, with Chromium through Playwright. The server had
its own port, its own database, and a repository that is not real. A program with the name `claude`
gave the answers. The pictures show only this synthetic data.

## The pages

- **Width.** The drafts, the drafts with the message about other parts, and the Steps page have no
  horizontal scroll of the page at 375 and at 1280 pixels, in light and in dark mode. A long name of a
  part goes to the next line.
- **Parts.** A new draft had `apps/web` as selected, and two other parts as not selected.
- **A correction.** With the keyboard only, `apps/web` was removed and `apps/api` was selected. The
  focus stayed on the box. After a new load, the draft still had `apps/api` and the message, and no
  second model had started.
- **The first parts again.** The message went away. Without a selected part, it came back.
- **Write again.** One click started one run. The new draft had `apps/api`, and no draft had the
  message.
- **The Steps page** showed the path and the text of the four spec and plan files.
- No page loaded anything from another server, and the console had no error.

| Picture | What it shows |
|---|---|
| [drafts-1280-light](drafts-1280-light.png) | New drafts with their parts |
| [other-parts-1280-light](other-parts-1280-light.png), [other-parts-1280-dark](other-parts-1280-dark.png) | The first draft after a correction |
| [other-parts-375-light](other-parts-375-light.png), [other-parts-375-dark](other-parts-375-dark.png) | The same on a phone |
| [steps-375-light](steps-375-light.png), [steps-1280-dark](steps-1280-dark.png) | The files on the Steps page |

After the pictures, the review moved one attribute for screen readers (`role="status"`). The look is
the same, and the browser check did not run again.

## One real run of the model

A temporary clone had rules for all items, for `apps/web`, and for a package with design tokens. The
idea was to show the total price of an order on the page. The run cost 0.09 USD.

- The draft had the part `apps/web`, and the ticket text ended with `Parts: apps/web`.
- It used the rules of the repository: a file in `docs/specs/`, an identifier for each criterion, and
  a test that fails first.
- It used the rules of `apps/web`: the name of the component, and a look in a real browser.
- It did not use the rule of the other part about tokens.

## The text without files

The instructions for the model without `.koba` files are the same text as on `main` before this
change. A script compared both.

Not tested: a draft in a real tracker, a second real run after a correction of the parts, and a plan
with these rules in a real Rex session.
