# Reset History Settings restyle

- Reused the Settings page header, content scroller, cards, row stacks, and text rows. The table fills the History card with five flexible columns. Previous reset and interval moved into the expanded row. Renamed Diagnostics inside Reset History to Filtered readings.
- Verified that the original scheduled resets retained their classification and belonged to the five-hour quota. The Weekly summary shows the other quota count alongside its scoped count.
- An intervening timestamp-only reading previously suppressed the interval. The row now displays an estimated span between verified resets and flags the intervening observation. Automatic interval averages still exclude that span.
- All 41 Swift tests and the unsigned Release build passed. Captured the real Settings view through a read-only AppKit preview at minimum, default preview, and maximized screen sizes. Inspected the extra scrolled capture at minimum width to check all five table columns. The capture harness did not start polling, edit stored data, or replace the running app.
- Screenshots are in `.build/reset-history-screenshots`. The app bundle for this restyle is in `.build/reset-history-restyle/Build/Products/Release/Codence.app`.
