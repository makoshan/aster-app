# LuckRing wake-evidence validation

Last updated: 2026-09-02 (Asia/Shanghai)

Overall status: **not yet passed on physical hardware**. The software and
simulator gates below pass, but signed installation and the required three
nights of observation remain external gates. This document does not treat a
simulator build or an earlier successful data read as a substitute.

## Evidence available now

| Gate | Status | Evidence |
| --- | --- | --- |
| Explicit firmware type-4 becomes `wakeMarker` | Pass in deterministic tests | Type-4 and truncated-stream cases are tested separately |
| Stream boundary never becomes wake evidence | Pass in deterministic tests | Legacy `nil` and `streamBoundary` return no evidence |
| Non-zero activity within 90 minutes upgrades the label | Pass in deterministic tests | Before/zero/late activity remains `sleepEnded` |
| Evidence freshness expires after two hours | Pass in deterministic tests | Exact boundary and boundary-plus-one-second are tested |
| Connected refresh is limited to once per 30 minutes | Pass in deterministic tests | First, 29:59, 30:00, busy, disconnected, and future-time cases are covered |
| Replayed history remains idempotent | Pass in existing state tests | Records remain keyed by device timestamps |
| Chinese and English evidence/privacy text | Pass | Both strings files validate and the simulator app builds |
| Privacy-safe connection diagnostics | Pass in deterministic tests | 200-entry in-memory limit and forbidden-field assertions pass |

## Signed build and installation

At least one paired iPhone was reachable on 2026-09-01; identifiers are not
recorded here. The unsigned simulator build succeeds. The signed device build
did not complete because the local Xcode account had no usable login token and
the existing development certificate was no longer valid. No app was installed
or launched from this build.

To resume this gate:

1. Sign in again under Xcode Settings → Accounts and create/download a valid
   Apple Development certificate for the Aster team.
2. Build with a controlled bundle identifier and HealthKit entitlement.
3. Install and launch on the intended paired iPhone.
4. Confirm Bluetooth permission, connection, history completion, a stable spot
   heart-rate reading, diagnostic export, disconnect, and reconnect.

Do not commit team IDs, bundle IDs, device identifiers, profiles, or signing
material when recording the result.

## Three-night observation record

Use local notes for exact personal times. Only copy anonymized pass/fail results
into this table; do not commit raw packets or health exports.

| Night | Ring worn continuously | Explicit sleep-end label | Later activity label | False label from stream boundary | Offline operation | Result |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Pending | Pending | Pending | Pending | Pending | Pending |
| 2 | Pending | Pending | Pending | Pending | Pending | Pending |
| 3 | Pending | Pending | Pending | Pending | Pending | Pending |

P0 passes only when all three nights avoid a stream-boundary false positive,
explicit type-4 records appear as `sleepEnded`, eligible later activity upgrades
to `activityAfterSleep`, replay does not duplicate records, reconnect leaves no
stale operation, the non-bed-exit wording remains visible, and offline BLE use
works. Until then, Aster must not trigger wake notifications or automation.

## Raw-motion experiment status

- **Closed Cenew SDK:** blocked pending written model/firmware support, timestamped
  X/Y/Z API documentation, units/rate, offline behavior, privacy disclosure,
  App Store rights, and redistribution terms. No vendor framework or speculative
  public adapter is committed.
- **Colmi R02:** blocked pending an owned physical sample and exact hardware and
  firmware identification. No `A1` command has been sent, no unit or sample-rate
  result is claimed, and no Aster product code is added.

The acceptance gates and known public research paths are maintained in
[`the PulseLoop learning review`](../research/2026-09-01-pulseloop-codebase-learning-review.md).
