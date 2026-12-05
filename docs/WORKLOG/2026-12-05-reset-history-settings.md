# 2026-12-05 — Reset History in Settings

- Moved Reset History to a dedicated Settings pane directly below Usage and removed its popover shortcut and standalone window.
- Reused the account summary, weekly-first quota filter, event editing, and CSV/JSON export in the Settings pane.
- Updated the README, product rules, decisions, and handoff to reflect the new entry point.
- Verified the unsigned Release build and `git diff --check`. Visual checks in the running app remain open.
- Recorded the user's Terminal output preference in `AGENTS.md` and pointed to it from the handoff.
- The user's screenshot confirmed the new sidebar entry and weekly empty state. Matched Reset History's text to Usage with 15-point medium body text and 17-point semibold section headings, and enlarged the native toolbar controls.
- A follow-up screenshot showed a blank sidebar and pane with only the empty-state message visible. Moved Reset History onto the shared Settings scroll layout, with an inline empty state and lazy event rows.
