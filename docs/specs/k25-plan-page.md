# K25: A Plan page in the top menu

Issue: #36. Release: `v0.20.0`. State: built. The owner accepted the decisions 1 to 4 in the issue on
2026-12-26. This spec changes decision 1 of [K18](k18-planner.md). The other decisions of K18, and
those of [K24](k24-planner-rules.md), stay.

## Goal

I open "Plan" in the top menu and write an idea at once. I do not open the tickets of a repository
first.

## Decisions

1. **The top menu has "Plan"** directly after "Tickets". It opens `/plan`.
2. **Without a selection,** the page offers each repository with a clone on this computer, and shows
   the last 20 plans of all repositories.
3. **`/plan?repos=owner/name`** offers and shows only the selected repositories. The parameter is the
   same as on `/tickets`. Each selection shows its last 5 plans, as before.
4. **The Tickets page has no planner.** Its link "Plan new work" keeps the selected repositories.

### Small decisions

5. **A selected repository without a clone is not in the form,** and the page names it. The issue
   says that the page offers the selection. But the model reads the clone, so such a plan can only
   fail. Plans that exist stay on the page.
6. **Koba accepts only a repository that the page offers,** also from an event that is sent by hand.
7. **With one repository to offer, there is nothing to select.** The form shows its name. With more
   than one, the first option is "Select a repository", so that Koba never selects one for me.
8. **An error keeps the text and the selected repository,** also an error from a file of the
   repository.
9. **Each plan has the name of its repository,** except when exactly one is selected. Then the top of
   the page has the name.
10. **A folder counts as a clone with the rule of K17:** the path in `koba.json`, and if it has none,
    the folder that Koba found. Names compare without upper and lower case, and each one is there one
    time.

## Limits

- A new clone is in the form after the next read of the workspace.
- Not included: a change of the model, its prompt, the drafts, or the trackers, saved groups of
  repositories (#9), and a mark in the menu for the open page.

## Criteria

```gherkin
Scenario: K25-AC1 The menu
  Given any page of Koba
  When I select "Plan" in the top menu
  Then I see the page /plan with the form for an idea

Scenario: K25-AC2 Select a repository on the page
  Given two repositories with a clone, and no selection in the address
  When I open /plan
  Then I can select each of the two, and none is selected for me
  When I select one and send an idea
  Then the drafts for this repository are on the page

Scenario: K25-AC3 No repository
  Given two repositories with a clone
  When I send an idea without a repository
  Then Koba starts no plan and tells me to select a repository
  And my text is still in the form

Scenario: K25-AC4 Plans of all repositories
  Given plans of two repositories
  When I open /plan
  Then I see both plans, each with the name of its repository
  When I open /plan with one repository in the address
  Then I see only the plans of this repository

Scenario: K25-AC5 From the tickets
  Given the Tickets page with one selected repository
  Then the page has no planner form
  When I select "Plan new work"
  Then the Plan page opens with this repository selected

Scenario: K25-AC6 The planner does the same as before
  Given drafts on the Plan page
  Then I can change, leave out, revise, and add a draft, move a ticket to Todo, and start an agent

Scenario: K25-AC7 A visitor that Koba does not know
  Given a request without the name of a person
  When I open /plan
  Then I can read the plans, but I have no form
  And an event that is sent by hand starts no plan

Scenario: K25-AC8 No clone
  Given no repository with a clone on this computer
  When I open /plan
  Then the page says that Koba found no clone, and has no form
```

## Proof

The tests have the identifiers in their names. The tests of K18, K20, and K24 now open `/plan`, and
they prove K25-AC6 together with one test for the button that starts an agent.
`evidence/k25/NOTES.md` has the look at the page in a browser.
