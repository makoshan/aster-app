# LuckRing local BLE implementation — 2026-09-11

Tasks 1–7 are implemented with the requested public-source substitution for
Task 1 Steps 1–2. Task 8 (all real-device and 24-hour wear work) was deliberately
skipped. No band was connected or health data captured for this work.

- Protocol: pinned PulseLoop revision `b35646d0c02329a43b447c8ef708fa9e84fc7695`,
  CC BY 4.0 attribution, F618/B001/B002, strict 20-byte framing, fabricated fixtures.
- Core: serial device/activity/heart/oxygen/sleep requests; ACK/deduplication,
  12-second timeout, 1.5-second settle heuristic; validated source-labelled snapshots.
- Storage: existing encrypted state file, backward-compatible optional band data,
  idempotent device/kind/time upserts, preserved competing health sources.
- App: explicit device selection, RSSI order/identifier suffix, saved association,
  restoration, reconnect/disconnect/forget, partial-sync and storage-failure states.
- UI/privacy: Profile data-source entry, bilingual strings and Bluetooth purpose,
  no vendor network client, no raw-frame persistence, deletion through existing action.
- Sleep: only returned deep/light fragments; no fabricated absent stages, complete
  night score, daily recovery sleep total or inferred night-boundary evidence.

## Verification

`swift test --package-path AsterCore`: **743 tests in 80 suites passed**, exit 0.
Includes 15 added LuckRing protocol/state/health tests, plus existing regressions.

`xcodebuild -project Aster/Aster.xcodeproj -scheme Aster -sdk iphonesimulator
-configuration Debug CODE_SIGNING_ALLOWED=NO -derivedDataPath /tmp/aster-cenew-sim build`:
**BUILD SUCCEEDED**, exit 0 (Xcode 26.3).

`git diff --check` and plist/project syntax checks passed. The BLE service scan
found no network client, URL or payload print. Tracked/addable files contain no
APK/XAPK/DEX/capture/framework artifacts. Core source is registered in the app's
PBX source build phase; package tests are discovered by SwiftPM (not app sources).

The baseline initially had 13 issues in 728 tests: synthetic reminder records
expired against wall-clock time, and an AHDS test read a missing sibling-repo
golden file. Test helpers now pass their fixture clock; the byte-for-byte golden
regression uses a committed synthetic snapshot from its existing stressedState
fixture. Production reminder code and assertions were not weakened. External
AHDS schema/conformance tooling was not run.

## Not verified

No actual LuckRing/TK18 model, firmware, pairing/first-time binding, field units,
clock/timezone, physical BLE sync, offline network behavior, background restoration,
installation/launch on a phone, battery impact or 24-hour stability was tested.
Source-derived sleep stage meanings remain provisional. The silence heuristic
cannot prove the device delivered every record. The minimal read path does not
send the upstream binding/settings bundle; factory-fresh requirements are unknown.

## Changed files

- `Aster/Aster.xcodeproj/project.pbxproj`
- `Aster/Aster/AppStore.swift`
- `Aster/Aster/BandDeviceView.swift`
- `Aster/Aster/CenewBandService.swift`
- `Aster/Aster/HealthDetailViews.swift`
- `Aster/Aster/Info.plist`
- `Aster/Aster/IntegrationSettingsView.swift`
- `Aster/Aster/PrivacyInfo.xcprivacy`
- `Aster/Aster/en.lproj/InfoPlist.strings`
- `Aster/Aster/en.lproj/Localizable.strings`
- `Aster/Aster/zh-Hans.lproj/InfoPlist.strings`
- `Aster/Aster/zh-Hans.lproj/Localizable.strings`
- `AsterCore/Package.swift`
- `AsterCore/Sources/AsterCore/AgentInsight.swift`
- `AsterCore/Sources/AsterCore/AsterCore.swift`
- `AsterCore/Sources/AsterCore/BandHealth.swift`
- `AsterCore/Sources/AsterCore/CenewBandProtocol.swift`
- `AsterCore/Sources/AsterCore/CenewBandStateMachine.swift`
- `AsterCore/Sources/AsterCore/HealthDetails.swift`
- `AsterCore/Sources/AsterCore/PrivateAgent.swift`
- `AsterCore/Sources/AsterCore/TimelineExperience.swift`
- `AsterCore/Tests/AsterCoreTests/AgentInsightTests.swift`
- `AsterCore/Tests/AsterCoreTests/AgentPipelineTests.swift`
- `AsterCore/Tests/AsterCoreTests/AgentSkillRuntimeTests.swift`
- `AsterCore/Tests/AsterCoreTests/BandHealthTests.swift`
- `AsterCore/Tests/AsterCoreTests/CenewBandProtocolTests.swift`
- `AsterCore/Tests/AsterCoreTests/CenewBandStateMachineTests.swift`
- `AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/activity.json`
- `AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/heart-history.json`
- `AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/manifest.json`
- `AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/oxygen-history.json`
- `AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/sleep.json`
- `AsterCore/Tests/AsterCoreTests/Fixtures/recovery.golden.json`
- `README.md`
- `README.zh-CN.md`
- `THIRD_PARTY_NOTICES.md`
- `docs/implementation/luckring-local-ble.md`
- `docs/privacy/luckring-band-data.md`
- `docs/protocols/cenew-f618.md`
