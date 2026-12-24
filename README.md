# Koba

Koba (工場, a small workshop) is a small software delivery center on
[Jido](https://github.com/agentjido/jido). It shows the real state of each
ticket and the evidence for it.

Release 0.1 only reads. It reads the open issues of one GitHub repository,
infers a state for each one, and lists what waits for a person. It sends no
write request to GitHub.

## Run

You need mise, Docker, and a `gh` login that can read the repository.

```sh
mise trust
mise exec -- mix deps.get
mise run server
```

Open <http://127.0.0.1:4150>. The page listens on loopback only and has no
sign-in. Koba reads the repository every five minutes. The repository name is
in `config/config.exs`.

`GITHUB_TOKEN` replaces the token of `gh`. Use a token with read access only
if you can: the `gh` token can also write, although Koba has no code that does.

## Check

```sh
mise run verify
```

## Design

- [K1: show the real state of each ticket](docs/specs/k1-observe.md)
- [K2: use shadcn components](docs/specs/k2-shadcn.md). Use a
  [SaladUI](https://salad-storybook.fly.dev) component before you write one.
- `lib/koba/tickets/rules.ex` holds the state rules. They do not use Jido.
- `lib/koba/tickets/ticket_agent.ex` is one durable Jido agent for each issue.

Jido is a beta, so `mix.exs` pins `3.0.0-beta.3` exactly.
