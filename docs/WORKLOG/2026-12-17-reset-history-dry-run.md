# Reset History detection and dry run

- Implemented quota lifecycle handling for weekly and five-hour Codex readings, stable active-window schedules, partial replenishment, persisted observation bounds, and uncertain timing after interrupted or long coverage gaps.
- Verified byte-for-byte SHA-256 matches for all seven live JSON files against the backup manifest. The store uses JSON files in Application Support. The preview verifies the backup again before reading it.
- The preview counts classified resets, idle timestamp slides, first-use transitions, and unresolved candidates. It protects saved classification overrides and notes.
- Run `python3 scripts/reset-history-audit.py preview "$HOME/Library/Application Support/Codence Backups/2026-12-17-reset-history"` to reproduce counts and record examples. The preview reads the verified backup.
- The approval gate precedes the migration and Settings redesign. The installed application and original data files were left in place.
- Verified the unsigned Release build, 12 Reset History regressions, the backup and preview fixture, and identical repeat previews. The full suite passed 39 of 40 tests. The existing countdown test expects `1 day left` while the pre-existing menu-bar changes render `1d 0h left`.
