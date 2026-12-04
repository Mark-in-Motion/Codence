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

The detector requires a schedule advance of more than one minute. A gain of at least two percentage points is recorded as observed replenishment. Other schedule changes are suspected events. Early classification requires the observation range to end more than a minute before the old schedule, and scheduled classification requires the range to contain the old schedule and the next timestamp to be consistent with it. Each event preserves both readings and an observation range, since the RPC reports neither a reset timestamp nor a source observation timestamp. Nearby implied starts in the same poll link the two quotas for summary counts while preserving their individual records.
