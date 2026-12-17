# Handoff

## Resume here

Codence has been created from the Claudence UI foundation and converted to a Codex app-server integration.

Follow the Terminal output rules in `AGENTS.md` when sharing local paths or launch instructions.

## Current reality

- the target is an independent Codence project
- browser-cookie and Keychain credential handling are removed
- the app discovers Codex CLI or accepts a chosen executable
- ChatGPT browser sign-in is initiated through the app server
- the browser login uses the app server's local success page, and Settings hides sign-in when already connected
- login completion lookup and waiter registration now happen under one lock, closing a callback timing race
- canonical and additional quota buckets are mapped dynamically
- quota cards, progress bars, menu-bar labels, and history show remaining percentages like the Codex usage site; stored snapshots and pacing keep used percentages
- reset countdowns under three days now show day and hour detail when at least a day remains, matching the Codex usage site's weekly limit precision
- the popover now aligns both quota cards and shows relative time until reset; hover reveals the exact reset date and time
- pace wording uses plain-language risk and an even-pace comparison instead of a projected usage percentage above 100%
- token activity is optional and cached independently from required rate-limit data
- the popover preserves the Claudence layout while Settings carries Codex-native account data
- cached fallback, refresh scheduling, retry, pacing, history, and diagnostics remain
- the nvm Codex launcher requires its sibling Node directory on PATH when started by the GUI app; this is now injected into the child process environment
- menu-bar artwork is now transparent monochrome code-drawn template art; the opaque square PNG was removed
- `./scripts/install-local.sh` builds Release and installs to `~/Applications` without overwriting an existing app; source setup and recovery are documented in the README
- GitHub CI is configured for Swift tests and unsigned Debug/Release builds
- the Refresh button now shows a spinner while checking, and a fixed-height status row reports updated, unchanged, or failed results without resizing the popover
- 28 Swift tests pass, including refresh outcome and in-flight-state coverage; unsigned Debug and Release Xcode builds pass
- the local installer created a runnable arm64 `Codence.app` in a temporary install directory, and a second run correctly refused to overwrite it
- the public source repository is https://github.com/Mark-in-Motion/Codence; a fresh public clone, Release installation with `install-local.sh`, Finder launch, live account connection and refresh, and Launch at Login registration were reported successful on 2026-09-17
- Settings → About now links to the README's manual uninstall instructions, which separate app removal from optional local-data removal
- the README now shows Codence-specific popover and Settings screenshots from `docs/images/`, with a concise feature list; the screenshot documentation gate is complete
- v0.1.0 is published on GitHub as a source-only pre-release with no app or DMG asset; public repository metadata is set
- the README now gives the v0.1.0 release's **Assets → Source code (zip)** as the main install path, with `git clone` as a developer alternative
- the verified Apple account is free and has an Apple Development identity, not a Developer ID Application certificate; normal signed/notarized distribution is deferred until Apple Developer Program membership

## Reset History

- The quota lifecycle detector and redesigned Settings pane are in the checkout. Reset History is weekly-first and uses the shared Settings cards for allowance, summary, and history. The table stretches with the window. Expanded rows use a width-bounded inset and hide exact timestamps and evidence under Technical details. Filtered readings is collapsed by default.
- The approved migration retained all original records and marked false candidates for Filtered readings. The verified backup is stored locally outside the app data directory.
- Use the rebuilt Release app for this ledger format. An older binary can rewrite the JSON while omitting the new diagnostic fields.

- The existing polling path records resets for identified accounts. Legacy usage samples were not backfilled because they lack account identity. The local CLI schema and a live rate-limit check confirmed support for both quota durations, expected timestamps, and an account ID for the tested account.
- Readings without an account ID or usable reset schedule cannot establish a baseline. The backend does not provide timestamps for actual reset events, the reason for a reset, absolute capacity, or source freshness.

## Weekly pace wording

- Expanded popover shows Target above Used. The pace badge reads Ahead of target, On target, or Behind target.

## Open manual gates

- verify Reset History in both macOS appearances, including empty and populated views, sorting, row expansion, edit and export dialogs, and a real allowance reset

- validate the local browser success page in a signed-out account
- compare remaining percentages and reset times in the rebuilt app with the current Codex usage site
- visually confirm the revised popover and new menu-bar icon in light and dark appearances on the running Mac
- visually confirm that manual Refresh animates, settles on the correct result, and keeps the popover height fixed
- verify missing/outdated Codex recovery UI
- verify Launch at Login actually starts Codence after a logout/login or restart; registration alone is not enough
- after Apple Developer Program enrollment, Developer ID-sign and notarize a DMG, then test the exact downloaded binary on a clean Mac before offering it
