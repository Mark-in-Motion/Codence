# 2026-12-04 — Reset History

- Inspected the app-server schema, polling, recovered cache, and local usage history. The installed CLI and a live read confirmed an account ID and both expected reset timestamps. The existing sampled history lacks identity and can omit countdown-only changes, so recording starts with the first identified live reading.
- Added a persistent per-account reset ledger with atomic baseline updates, evidence and schedule classifications, possible time ranges, linked quota events, and corrected classifications with notes.
- Added the weekly-first Reset History window, summary statistics, quota filters, and CSV/JSON export. Notifications are deferred.
- The simulated macOS runtime smoke test passed a 25% to 87% change through the normal poll path and persisted one early weekly reset. Desktop automation could not inspect the accessory app's controls, so light/dark layout and export dialog acceptance remain open.
- Final verification passed all 37 Swift tests, unsigned Debug and Release Xcode builds, and `git diff --check`.
