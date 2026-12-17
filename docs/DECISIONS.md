# Decisions

## 2026-12-17

### Detect quota-window lifecycle before interpreting timestamp changes

Stored Codex responses showed sliding timestamps at full allowance for both canonical quotas. Treat those readings as Not Started and use the first active reading to anchor the schedule. Compare fresh readings to the persisted observations after a restart or refresh interruption. Record an observation range and leave timing unresolved when the gap is too broad or coverage is interrupted. Use the account, plan, and quota bucket boundaries before comparing readings.

### Retain discarded candidates as diagnostic records

Mark false candidates inside the atomic reset ledger and exclude them from the primary table and statistics. Keep their original evidence and account association available for troubleshooting and export. A reviewed classification is applied separately from automatic evidence and user overrides.

## 2026-12-04

### Show day and hour detail near quota resets

Reset countdowns under three days include both days and hours when at least one day remains, so the weekly quota card stays useful as its reset approaches. Longer countdowns remain in whole days, and shorter countdowns retain hour/minute detail.

### Place Reset History in Settings

Reset History sits directly below Usage because it records changes to the allowances described there. A dedicated Settings pane gives the history filters, event list, and export controls room while keeping the popover focused on current allowance.

### Start Reset History with account-identified live readings

The existing usage history lacks account identity and can drop nearby readings with unchanged percentages, including countdown changes. It is unsuitable for historical reset backfill. Reset History starts with a fresh baseline, bounds observation gaps to one hour for five-hour quotas and one day for weekly quotas, and keeps account history separate using a hash of the rate-limit response account ID. The app server exposes no quota capacity or reset reason, so the UI treats replenishment and classification as different evidence and leaves notifications deferred.

## 2026-09-17

### Keep uninstall manual and documented

Settings → About links to the public README's Uninstall section. Codence does not remove itself or its data. The instructions distinguish removing the app from optionally deleting its Application Support data and explain how to disable Launch at Login.

### Reserve a stable place for refresh feedback

The popover always reserves one status row below Refresh, so loading, success, unchanged, and failure messages do not resize it. A successful check is "unchanged" only when the previous snapshot was live and quota values, reset times, and limit metadata match; fetch timestamps and provenance do not count as new usage data. A recovered cache is a failed refresh, not a successful update.

### Keep source installation separate from a public binary release

The repository includes a non-overwriting local source installer for people with Xcode. No unsigned app is advertised as a downloadable release. A public binary remains gated on Developer ID signing, notarization, Gatekeeper verification, and clean-Mac acceptance.

The public v0.1.0 release is a source-only pre-release. The current free Apple developer account has an Apple Development identity but no Developer ID Application certificate, so app/DMG distribution remains deferred until Apple Developer Program membership. Launch at Login registration has been verified, but actual launch after login or restart has not.

### Draw the menu-bar mark as a true template

The earlier full-color PNG had an opaque background; setting `isTemplate` caused macOS to tint that background into a gray block. The menu-bar mark is now drawn with transparent monochrome paths, while the full-color icon remains available for About and the app bundle.

### Make the popover reset and pace language glanceable

Both main quota cards use the same two-line reset footer with a relative countdown. Exact reset timestamps remain available on hover. The pace strip says whether usage is fast, slow, or on track; expanded details compare used percentage with an even-time pace. The popover no longer displays projections above 100% usage, which looked like an official quota value rather than a local estimate.

### Show remaining allowance in user-facing quota views

The Codex app server reports `usedPercent`, while the Codex usage site displays remaining allowance. Codence keeps consumed percentages in persisted snapshots and pacing calculations, and derives `100 - usedPercent` for quota cards, progress bars, menu-bar labels, and Settings history. Pace and projection remain explicitly labeled as Codence estimates.

### Use the local browser sign-in success page

Codence requests the app server's local success page instead of the optional hosted page, which could prompt the browser to open the ChatGPT desktop app. When the account is already connected, Settings shows connection status rather than inviting another sign-in.

## 2026-09-16

### Use the Codex app-server protocol

Codence integrates with `codex app-server --stdio` instead of scraping browser cookies, parsing rollout files, or calling undocumented web endpoints.

### Require an installed Codex

Codence discovers the user's Codex executable and supports a manual override. It does not bundle or redistribute an OpenAI binary.

### Let Codex own authentication

Codence reuses Codex authentication and can initiate its browser login flow. It never reads `~/.codex/auth.json` or stores OpenAI tokens.

### Monitor ChatGPT subscription usage only

API organization usage and costs require a different admin-key product and are outside v1.

### Keep account actions read-only

Credits and reached-limit state may be displayed, but Codence does not redeem credits, sign out, or send owner notifications.
