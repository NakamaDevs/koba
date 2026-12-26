# Evidence for K27: show the missing warning icons

Date: 2026-12-26. The code of this change, on macOS, with Chromium through Playwright. The server had
its own port, its own database, and synthetic data. It read no repository and no tracker.

## Before the change

The new tests failed. The test of all names found the five places with `lucide-circle-alert` and
`lucide-triangle-alert`, in three files, and no other name. The tests of the five warnings also failed.

## The pages

Each warning was open at 375 and at 1280 pixels, in light and in dark mode: 20 looks. Each time, the icon
had a size above 0, its picture from the stylesheet, and the color of its text. The console had no error,
and no page loaded anything from another server.

| Picture | What it shows |
|---|---|
| [flash-1280-light](flash-1280-light.png) | The message of an error |
| [config-375-dark](config-375-dark.png) | An error in `koba.json` |
| [run-1280-dark](run-1280-dark.png) | The error of a run |
| [publish-375-light](publish-375-light.png) | The error before a report goes out. Nothing was sent |
| [check-first-1280-light](check-first-1280-light.png) | "check first" on the Tickets page |

## Found, and not changed

At 375 pixels, the question before a publication makes the page 448 pixels wide, because its three buttons
stay in one line. The width is the same with the old icon name and without the warning, so this change
does not cause it.
