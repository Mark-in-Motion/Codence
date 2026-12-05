# 2026-12-05 — Weekly pace labels

- Renamed the expanded popover section to Weekly pace and put Target above Used.
- Updated the pace badges to Ahead of pace and Behind pace. On track, the warning, and the calculations retain their existing behavior.
- Verified with an unsigned Release Xcode build and `git diff --check`.
- Follow-up changed the badges to Ahead of target, On target, and Behind target to match the Target row. The banner still shows the weekly allowance remaining and the pacing warning when applicable.
- The unsigned Release build passed. The user confirmed the live popover wording with a screenshot showing Ahead of target, 64% left, a 28% target, and 36% used.
