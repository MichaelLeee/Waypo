# Plan

Goal: the proxy app that explains itself.

0. Clean up: one Home screen, one Start button.
1. Trust: device tests, diagnostics, profile backup.
2. Routing: Rules / Global / Direct, presets, "why this route?".
3. Smart: fastest-server selection, failover, menu bar control.
4. Power: rule editor, version history, sync.
5. Ship: license, privacy policy, developer account.

Structure: move into local packages one at a time (Model, Persistence, Import,
Engine, Features), with CI passing after each move.

## Reported, to verify on a real Mac

- Panels (Rules, Groups and others) were unusable at their default sheet size.
- Check every panel's add, edit and delete actions.
- Import: success message, no repeat imports, fills an empty named profile.
