# Reset History expanded row

- Added a width-bounded inset with reset estimate, expected date, previous reset and estimated interval, and allowance. Kept interval warnings visible and moved exact dates and evidence into a closed Technical details disclosure.
- Displayed elapsed days and hours without rounding into the next day.
- Verified that a scheduled-count increase came from a new replenishment recorded after the backup. No detection, classification, or storage code changed.
- The Swift suite passed 41 tests and the unsigned Release build passed. The read-only Settings preview captures are in `.build/reset-history-detail-screenshots`. The build is in `.build/reset-history-details/Build/Products/Release/Codence.app`.
