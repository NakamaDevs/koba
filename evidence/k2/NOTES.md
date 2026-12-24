# K2 evidence, 2026-12-24

- `red.txt`: 4 of 12 page tests failed before the change.
- `red-close-button.txt`: the test for the Close button failed before its fix.
- Tailwind 4.3.0: exit 137, and `codesign -v` reports an invalid signature. The
  file has the official checksum, so the published binary has the fault.
- Tailwind 4.3.5: valid signature and official checksum.
- Chrome, with real tickets: the list, a ticket, the alert for ticket 999, the
  theme menu (light, dark, and the selection after a reload), and a frame of
  390 pixels with no sideways page scroll. No script error in the console.

The browser run found two faults that the tests did not: Close was not visible,
and the "Source" link had extra space. Both are corrected.
