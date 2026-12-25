# K2: Use shadcn components for the interface

Issue: #16. Release: `v0.1.0`. State: built. The owner asked for this on 2026-12-24.

## Goal

Koba uses shadcn components for almost every part of its interface.

## Decisions

1. **SaladUI, not React.** shadcn/ui is a React library. Koba is a LiveView
   application. SaladUI is a port of the shadcn components to LiveView, so
   Koba keeps one language and one build.
2. **SaladUI is a pinned dependency.** Koba does not copy its source. If a
   component needs a change that `class` cannot make, copy that one component.
3. **The theme is the shadcn `neutral` theme.** `assets/css/theme.css` holds
   its variables. Use the variables, not fixed colors.
4. **daisyUI is removed.** Two component systems must not mix.
5. **Heroicons stay** for SaladUI, which uses them. Koba uses Lucide (K3).
6. **The stylesheet build is a check.** In 0.1 the Tailwind binary stopped, the
   page had no styles, and no check failed.

## Criteria

```gherkin
Scenario: K2-AC1 Show the state as a badge
  Given a ticket that waits for a person
  When I open the ticket list
  Then a shadcn badge shows its state
```

```gherkin
Scenario: K2-AC2 Go back from a ticket
  Given I opened a ticket
  When I select "Tickets" in the breadcrumb
  Then I see the ticket list
```

```gherkin
Scenario: K2-AC3 Show an error as an alert
  Given no ticket has the number 999
  When I open the ticket 999
  Then I see the ticket list
  And a shadcn alert shows "Ticket not found"
```

```gherkin
Scenario: K2-AC4 Select a theme
  Given the page uses the light theme
  When I select "Dark" in the theme menu
  Then the page uses the dark theme
  And the page still uses it after a reload
```

```gherkin
Scenario: K2-AC5 Fail when the stylesheet has no component styles
  Given the stylesheet build does not make a file
  When I run "mise run verify"
  Then the command fails
```

## Proof

| Criterion | Level |
|---|---|
| AC1, AC2, AC3 | LiveView test |
| AC4 | A run in a real browser |
| AC5 | A test reads the built stylesheet, and `verify` builds it first |
