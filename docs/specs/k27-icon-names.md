# K27: Show the missing warning icons

Issue: #42. Release: `v0.22.0`. State: built.

## Goal

Each warning shows its icon again, and a test finds the next icon name that does not exist.

## Cause

Koba uses Lucide 1.96.0. This version has no `circle-alert` and no `triangle-alert`. The stylesheet gets one
class for each SVG file of the set, so a wrong name gives no class, no icon, and no error.

## Decisions

1. **The five places get the present names of the same icons.** The Lucide set stays at its version.

   | Place | Old name | New name |
   |---|---|---|
   | Message of an error, in `core_components.ex` | `lucide-circle-alert` | `lucide-circle-exclamation-point` |
   | Error in `koba.json`, in `core_components.ex` | `lucide-circle-alert` | `lucide-circle-exclamation-point` |
   | Error of a run, in `task_live.ex` | `lucide-circle-alert` | `lucide-circle-exclamation-point` |
   | Error before a report goes out, in `task_live.ex` | `lucide-circle-alert` | `lucide-circle-exclamation-point` |
   | "check first", in `tickets_live.ex` | `lucide-triangle-alert` | `lucide-triangle-exclamation-point` |

2. **A test compares each `lucide-` name in `lib` and `assets/js` with the SVG files in `deps/lucide/icons`.**
   When a name is missing, the test names the icon and its file.
3. **A name must be complete in the code.** Tailwind reads the source, so it cannot find a name that the code
   makes from parts, such as `"lucide-#{name}"`. The test reports such a name as missing.

## Limits

- The test does not check the Heroicons.
- The size, the color, and the text of the warnings stay the same.

## Criteria

```gherkin
Scenario: K27-AC1 The five warnings
  Given the five places in the table
  When Koba shows each warning
  Then its icon has the new name, and the icon set has an SVG file with this name

Scenario: K27-AC2 All icon names
  Given all files in lib and assets/js
  When the test compares each lucide name with the icon set
  Then no name is missing

Scenario: K27-AC3 A wrong name
  Given a text with a correct name, a name that the set does not have, and a name made from parts
  When the test looks for missing names
  Then it reports the second and the third one with their file, and not the first one
```

## Proof

The tests have the identifiers in their names. A look at the pages in a real browser shows that the icons are
visible. The result goes in `evidence/`.
