# Changelog

## [Unreleased]

### Added

- Read the open issues of one GitHub repository, with no write request.
- Infer a state for each issue from its board status, comments, and tags.
- Show "Waiting for you" and the evidence for each state on a local page.
- Keep each state in PostgreSQL through one durable Jido agent for each issue.

### Changed

- The interface uses shadcn components from SaladUI. daisyUI is removed.
- A menu selects the light, dark, or system theme.

### Fixed

- The page had no styles, because macOS stopped the Tailwind 4.3.0 binary.
  Koba uses Tailwind 4.3.5, and `mise run verify` builds the stylesheet.
