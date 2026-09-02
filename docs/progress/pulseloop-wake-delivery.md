# PulseLoop learning and wake-evidence delivery

## Goal

Implement the complete software scope of
`docs/superpowers/plans/2026-09-01-pulseloop-learning-and-wake-detection.md`:
preserve explicit F618 sleep-end evidence, derive conservative post-sleep
activity evidence, refresh connected history, improve spot-HR reliability,
provide privacy-safe diagnostics, define the gate for any future SDK-neutral
motion interface, and ship clear validation material.

Non-goals: claiming raw IMU on F618, claiming confirmed bed exit, committing a
closed SDK, flashing unknown firmware, or fabricating physical validation.

## Success criteria

- Only an explicit firmware type-4 record becomes `wakeMarker`.
- Wake evidence distinguishes sleep end from later activity and never exposes
  an `outOfBed`/`confirmedAwake` state.
- Connected history refresh is rate-limited, mutually exclusive with another
  sync/measurement, and cancelled on link teardown.
- Spot HR ignores the warm-up echo and requires a stable sample cluster.
- Diagnostics are bounded, transient, user-exported, and contain no raw
  packet, device identifier, profile, or health-value fields.
- The LuckRing screen exposes evidence, freshness, and diagnostics in Chinese
  and English.
- Closed-SDK/Colmi validation gates are documented without bundling vendor code,
  adding a speculative source interface, or claiming hardware results.
- Focused tests, full AsterCore tests, simulator build, privacy/attribution
  audit, and any available physical-device gate are recorded truthfully.

## Architecture and approach

- Keep F618 framing/decoding in AsterCore, transport in `CenewBandService`, and
  persistence in the existing encrypted `AsterState`.
- Add pure, tested value types for sleep termination, wake evidence, refresh
  policy, HR stability, and diagnostics.
- Derive wake evidence at read time rather than persisting a duplicate fact.
- Keep diagnostic events in a 200-entry in-memory buffer and export only a
  whitelisted Codable report.
- Keep raw motion out of the product until written SDK/firmware contracts and
  owned hardware pass the documented gates.

## Progress log

- 2026-09-01: PulseLoop 2.6.0 source audit and implementation plan committed as
  `11bcfb0`.
- 2026-09-01: Execution started in isolated worktree
  `/private/tmp/aster-app-luckring-integration` on
  `codex/luckring-integration`.
- 2026-09-01: Focused Cenew baseline passed: 37 tests in 6 suites, 0 failures.
- 2026-09-01: Preserved explicit sleep termination and added conservative
  wake evidence. Six new compatibility/evidence checks pass.
- 2026-09-01: Added the connected 30-minute refresh policy and management-page
  evidence card. Four policy tests, paired localization validation, and the
  simulator build pass.
- 2026-09-01: Added a PulseLoop-attributed spot-HR stability window and wired
  it only to live measurements. Four stability tests and the simulator build
  pass; historical HR import remains unchanged.
- 2026-09-01: Added a 200-entry transient diagnostics ring, strict Codable
  allowlist, explicit temporary-file share flow, and bilingual privacy docs.
  Two negative/privacy tests and the simulator build pass.
- 2026-09-02: A paired iPhone is reachable, but signed installation is blocked
  by unavailable Xcode account credentials and an unusable development
  certificate. The three-night, closed-SDK, and Colmi hardware gates remain
  pending and are recorded without fabricated results.

## Verification

- Baseline command: `swift test --package-path AsterCore --filter CenewBand`
- Baseline result: passed, 37 tests in 6 suites, 0 failures.
- Full core command: `swift test --package-path AsterCore`
- App build: `xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -sdk iphonesimulator -configuration Debug build CODE_SIGNING_ALLOWED=NO`
- Final focused result (2026-09-02): 53 Cenew tests in 10 suites passed.
- Final full-core result (2026-09-02): 781 tests in 87 suites ran; 13
  pre-existing unrelated issues remain (12 reminder-fatigue expectations and
  one missing AHDS golden fixture). No Cenew test failed.
- Final simulator result (2026-09-02): unsigned iOS build passed.
- Attribution scan found source commit/license links on all adapted files.
  Secret/privacy scan found only explanatory documentation references; the
  diagnostics negative test excludes identifiers, packets, health/profile
  values, and API configuration from JSON.
- Physical gate: signed iOS build/install plus three-night observation; results
  must remain pending until the required device time has actually elapsed.

## Decisions and issues

- Physical tasks 7-9 require resources not contained in the repository:
  elapsed multi-night wear, an appropriately licensed Cenew iOS SDK, and/or a
  Colmi R02 device. Code and validation surfaces can be delivered now; pass/fail
  hardware evidence cannot be invented.
- Existing PulseLoop-derived files remain CC BY 4.0 with per-file attribution;
  Aster-original orchestration and UI remain MIT.

## Final review

The public software scope is implemented and ready to push. Focused tests and
the unsigned simulator build pass; the unrelated full-suite issues and all
external hardware/signing gates remain explicitly pending above.
