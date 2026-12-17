# Reset History migration and redesign

- After approval, stopped the previous checkout build and captured a fresh, SHA-256-verified snapshot of all seven Application Support JSON files. The new preview agreed with the approved result.
- Atomically marked false candidates for Filtered readings and preserved unresolved records. Independently compared the underlying archive and verified associated files against the backup before reopening the app.
- Replaced large event blocks with quota status, filter-aware summary, sortable columns, date estimates, expandable evidence, and collapsed Diagnostics. Retained classification and note editing plus both exports.
- Migration fixture checks an annotation-only update, identical rerun, preserved manual confirmation and note, untouched raw usage, stale backup rejection, and damaged backup rejection.

## Restore from the verified snapshot

Quit Codence and take a new verified backup of current data before rolling back. Restoring the prior ledger returns it to the backup's cutoff, so retain the newer copy for newer resets and notes. Restore only the reset ledger for migration rollback. The usage history and other files were unaffected by the migration.

```sh
cp -p "$HOME/Library/Application Support/Codence Backups/2026-12-17-before-reset-history-migration/Codence/History/reset_history.json" "$HOME/Library/Application Support/Codence/History/reset_history.json"
```

## Verification

- All 41 Swift tests and the migration fixture passed. The unsigned Release build succeeded. The countdown test now matches the already documented menu-bar format.
- Launched the Release app from the checkout and verified that migrated records stayed in their expected sections. Desktop automation could not open the menu-bar app’s Settings.
