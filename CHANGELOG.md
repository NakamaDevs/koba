# Changelog

## [Unreleased]

### Added

- Local settings for the workspace, the GitHub owners, and the repository, in
  `mise.local.toml`.

## [0.2.0] - 2026-12-24

### Added

- Show the closed tickets that left worktrees or branches on this computer, with
  their size, and say which are safe to clean. Koba removes nothing.
- Show the size of the caches that all worktrees share.

### Fixed

- A ticket that waits for a release or a deploy does not show "Released" or
  "Deployed". Each step has the name of its work.

## [0.1.0] - 2026-12-24

### Added

- Read the open issues of one GitHub repository, with no write request.
- Infer a state for each issue from its board status, comments, and tags.
- Show "Waiting for you" and the evidence for each state on a local page.
- Keep each state in PostgreSQL through one durable Jido agent for each issue.
- Show each repository of the workspace with its children, activity, open issues,
  and pull requests.
- Show the local work of a ticket that is not in `main`.
- Show the step of each ticket, from 1 (backlog) to 20 (published and reported).
- Give each state a color, and each wait an icon above its text.

### Changed

- The interface uses shadcn components from SaladUI. daisyUI is removed.
- A menu selects the light, dark, or system theme.

### Fixed

- The page had no styles, because macOS stopped the Tailwind 4.3.0 binary.
  Koba uses Tailwind 4.3.5, and `mise run verify` builds the stylesheet.
