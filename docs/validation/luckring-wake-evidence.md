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

Status on 2026-09-03: **the signed device build and installation succeed; first
launch is pending on-device trust of the developer profile.**

An earlier attempt recorded this gate as blocked because one Apple Development
certificate in the local keychain is revoked. That conclusion was wrong. A
second, valid Apple Development certificate for the same team is present, and
it is already embedded in the cached Xcode-managed development profile, which
also already covers the intended paired iPhone. Automatic signing selects that
certificate with no developer-portal round trip, which matters because this
machine holds no portal token and so cannot request provisioning updates.

Recorded results:

- The Debug device build succeeds and signs with the valid certificate.
- The signed bundle carries the HealthKit and HealthKit background-delivery
  entitlements.
- Installation onto the intended paired iPhone succeeds.
- Launch is refused until the developer profile is trusted once on the device,
  under Settings, General, VPN & Device Management.

Notes for repeating this:

- This repository deliberately ships a placeholder bundle identifier and an
  empty development team. Override both on the build command line instead of
  editing the project, so private identifiers never enter this repository.
- Manual signing fails against this profile because the profile is Xcode
  managed. Use automatic signing.
- The device must be unlocked or the developer disk image cannot mount.
  Occasional tunnel timeouts are safe to retry.

Still open in this gate: trust the profile once, launch, then confirm Bluetooth
permission, connection, history completion, a stable spot heart-rate reading,
diagnostic export, disconnect, and reconnect.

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
