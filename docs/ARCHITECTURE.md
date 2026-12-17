# Architecture

Codence is a SwiftUI macOS menu-bar app with typed state, protocol-bound services, and file-backed persistence.

## Runtime flow

1. `AppBootstrap` loads settings, cache, diagnostics, activity, and history.
2. `CodexExecutableLocator` resolves a validated Codex executable.
3. `CodexAppServerClient` launches `codex app-server --stdio` with the executable directory prepended to the child PATH, initializes JSON-RPC, correlates requests, and consumes login notifications.
4. `CodexUsageFetchService` verifies ChatGPT authentication, reads rate limits, maps dynamic quota windows, and independently refreshes token activity.
5. `SyncCoordinator` promotes a valid live snapshot or clearly labeled recovered cache.
6. Successful live snapshots feed local history and pacing.
7. `AppBootstrap` publishes a separate typed refresh-feedback state for the menu-bar button and status row. It compares meaningful quota data on successful checks without changing the trust state owned by `SyncCoordinator`.

## Boundaries

- `CodexAppServerServing` isolates the external process and RPC contract.
- `UsageFetchService` isolates quota mapping from orchestration.
- repositories persist settings, diagnostics, snapshots, activity, and history under Application Support.
- credentials remain entirely within Codex; Codence never reads its auth store.

## Compatibility

Required RPC methods are `account/read`, `account/login/start`, `account/rateLimits/read`, and `account/usage/read`. Missing methods are treated as an incompatible Codex installation and surfaced as recovery guidance.

## Reset History

The existing rate-limit fetch attaches a reset observation to live snapshots when the response identifies its account. The observation stores a SHA-256 hash of the backend account ID, canonical bucket and plan, local request bounds, and valid five-hour and seven-day readings. It does not require an extra poll. Bootstrap feeds only successful live snapshots to the reset history store. The store atomically saves its baseline and account-partitioned events in `Codence/History/reset_history.json` in Application Support, independently of the capped pacing history.

The detector recognizes Not Started, Active, and Exhausted for the canonical five-hour and weekly windows. A full allowance paired with a timestamp approximately one duration ahead is Not Started. Subsequent idle readings and first use establish the next baseline without creating reset candidates. The store retains the established active schedule independently of later reported timestamps, and persists each quota's latest usable observation with the ledger. An allowance gain plus a new schedule or return to idle is evidence of replenishment. An active timestamp change alone can produce an uncertain candidate when its implied start overlaps the observation range.

Every event records a possible time range and the original readings. Early classification requires the range to end before the previous schedule outside a one-minute allowance. Scheduled classification requires the range and successor timing evidence to agree with the schedule. Long or interrupted coverage leaves timing unresolved. Backend freshness and reset cause are unavailable, so classification overrides and notes remain separate from automatic evidence.

Historical cleanup uses a checksum-verified Application Support backup. The migration compares the live archive with that backup and atomically annotates existing records with a diagnostic reason or a reviewed classification. The ledger retains original readings, classifications, notes, and IDs. Raw usage remains in its own file. Run the migration with Codence quit to avoid concurrent polling writes.
