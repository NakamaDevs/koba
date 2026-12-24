# Changelog

## [Unreleased]

### Added

- Read the open issues of one GitHub repository, with no write request.
- Infer a state for each issue from its board status, comments, and tags.
- Show "Waiting for you" and the evidence for each state on a local page.
- Keep each state in PostgreSQL through one durable Jido agent for each issue.
