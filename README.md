# Aster

[简体中文](README.zh-CN.md) | English

Aster is a native SwiftUI health companion for iOS 17+. It is designed around local storage, explicit permission requests, user-controlled disclosure, and bring-your-own-key (BYOK) AI.

This repository is a privacy-clean open-source export created on 2026-08-21. It starts from a new Git history; the private development repository and its history were not copied.

## What is included

- `Aster/`: the iOS SwiftUI app and Xcode project.
- `AsterCore/`: the Swift package containing health models, local rules, evidence boundaries, and tests.
- App assets, localizations, bundled breathing audio, and the optional network contract.

## What is intentionally excluded

- The original Git history.
- Backend deployments, deployment secrets, website code, prototypes, Android work, and internal reports.
- APK/XAPK files, decompiled application source, private captures, logs, credentials, OAuth plist files, exported apps, and build output. The repository does include a clean, attributed implementation of the publicly documented Cenew F618 wire protocol.
- Personal Apple team IDs, bundle IDs, Google OAuth client IDs, private domains, Tailnet hosts, LAN addresses, and API values.

## Dependencies and external services

There are no third-party SDKs, binary frameworks, CocoaPods, or external Swift Package Manager dependencies. The app uses Apple platform frameworks such as SwiftUI, HealthKit, Vision, CryptoKit, Keychain, EventKit, CoreBluetooth, CloudKit, and AuthenticationServices. LuckRing support is compiled from reviewed Swift source in this repository; it is not a bundled vendor SDK. Its adapted portions and CC BY 4.0 attribution are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

“No third-party SDK” does not mean “no third-party network service.” Optional features can call public HTTP APIs directly:

| Service | When contacted | Data sent | Default |
| --- | --- | --- | --- |
| Cenew F618 / LuckRing | After the user taps Scan, grants Bluetooth access, and selects a nearby ring | Bluetooth commands and the profile needed by the ring; no Internet request | Disabled until the user scans |
| Apple HealthKit | After the user grants a system permission | Read inside the app process | Available, permission required |
| Google Health API | After the user configures OAuth and connects an account | OAuth and requested health records, directly between the device and Google | Disabled until configured |
| BYOK AI provider | After the user selects a provider, enters a key, and sends a prompt | Current prompt plus only the data or image the user authorizes | Offline local mode |
| Self-hosted OpenAI-compatible API | After the user configures a loopback, private-LAN, or HTTPS endpoint | Same as BYOK AI | Disabled until configured |
| Open-Meteo | When weather context is enabled and location access is granted | Coordinates needed for the forecast request | Permission required |
| Optional Aster-compatible backend | Only when a non-empty backend URL is configured | The summary defined in `Aster/BACKEND_API.md` | Disabled |

Provider presets are URL conveniences, not bundled SDKs or endorsements. Provider terms, retention rules, regional availability, and pricing apply independently.

## Privacy model

- The app begins with no sample health history in production mode.
- Health records, conversations, and user-entered records are encrypted in the app sandbox.
- API keys and Google OAuth tokens are stored in the device Keychain.
- HealthKit-derived data is not synced to iCloud. The current release keeps iCloud sync disabled.
- System health, calendar, camera, microphone, speech, location, motion, photo, and Bluetooth permissions are requested only after a user action.
- LuckRing data is read directly over Bluetooth without a vendor account or vendor cloud. Aster stores normalized battery, firmware, steps, distance, heart rate, oxygen, and sleep facts in its encrypted local state; it does not retain raw Bluetooth packets.
- LuckRing connection diagnostics keep at most 200 allowlisted operational events in memory. A temporary JSON file is created only after the user taps Export and excludes identifiers, health values, profile fields, raw packets, and API configuration.
- Google Health uses an iOS OAuth client, PKCE, and the system browser. No Google client secret belongs in the app.
- Cloud AI is opt-in. The app shows a separate authorization step before disclosing selected health values or attaching an image.
- Meal photos use Apple Vision on device by default. The optional meal service URL is empty.
- The app provides wellness context; it is not a medical device and does not diagnose, prescribe, or replace professional care.

Enabling an external service changes the data boundary. Review that provider’s policy before enabling it.

## Configuration

All project-specific network values are empty in source control:

| Build setting | Purpose | Committed value |
| --- | --- | --- |
| `PULSE_DIARY_API_BASE_URL` | Optional Aster-compatible summary backend | Empty |
| `PULSE_DIARY_APP_TOKEN` | Optional backend token, normally supplied through `ASTER_APP_TOKEN` at build time | No token committed |
| `PULSE_DIARY_MEAL_VISION_URL` | Optional meal-analysis endpoint | Empty |
| `PULSE_DIARY_GOOGLE_HEALTH_CLIENT_ID` | Google iOS OAuth client ID | Empty |
| `PULSE_DIARY_GOOGLE_HEALTH_CALLBACK_SCHEME` | Reversed Google iOS OAuth client ID | Empty |

Do not put production secrets in `project.pbxproj`, plist files, source files, screenshots, issues, or commits. Local `.xcconfig` files, signing material, OAuth plist files, and common secret-file extensions are ignored by `.gitignore`.

If a secret was ever committed, deleting the current file is not enough: rotate the secret and rewrite or replace the affected public history.

## Build

Requirements:

- macOS with Xcode 26 or newer.
- Swift 6.2 or newer.
- iOS 17 or newer for the app target.

Open `Aster/Aster.xcodeproj`, select the `Aster` scheme, choose an iPhone simulator, and build.

For a physical iPhone:

1. Replace `org.example.aster` with a bundle identifier you control.
2. Select your own Apple Developer team.
3. Enable HealthKit for that App ID and provisioning profile.
4. Configure only the external services you intend to test.
5. Grant permissions on the device yourself; a simulator build does not prove real-device access.

### LuckRing / Cenew F618

No original-app APK, vendor account, API key, or closed SDK is required. On a real iPhone, open **Settings → Data Sources → LuckRing**, tap **Scan for rings**, and select the nearby device. Aster then reads battery and firmware information and starts a four-stream history sync for activity, sleep, heart rate, and blood oxygen.

The management screen distinguishes an explicit firmware sleep-end marker from an incomplete stream, may show later non-zero activity as corroboration, and always states that this does not confirm leaving bed. Connected history refresh is limited to once per 30 minutes while the app remains active. Spot heart rate uses a warm-up and stability gate before saving a result.

Compatibility is limited to devices exposing the Cenew F618 service and B001/B002 characteristics. Follow the setup, deletion, troubleshooting, and real-device acceptance steps in [docs/guides/luckring.md](docs/guides/luckring.md). Protocol details and evidence boundaries are documented in [docs/protocols/cenew-f618.md](docs/protocols/cenew-f618.md). The current PulseLoop whole-repository review, reuse matrix, raw-IMU alternatives, and conservative wake-detection plan are in [the 2026-09-01 research report](docs/research/2026-09-01-pulseloop-codebase-learning-review.md) and [implementation plan](docs/superpowers/plans/2026-09-01-pulseloop-learning-and-wake-detection.md). Current physical-gate results are in [the wake-evidence validation record](docs/validation/luckring-wake-evidence.md).

## Test

```sh
swift test --package-path AsterCore
xcodebuild \
  -project Aster/Aster.xcodeproj \
  -scheme Aster \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

Export verification on 2026-08-21:

- AsterCore: 728 tests passed in 77 suites.
- iOS: unsigned generic-simulator build succeeded.
- Static scan: no copied personal endpoint, OAuth client ID, Apple team ID, private key pattern, credential file, exported app, or third-party SDK reference was found.

These checks do not prove real-iPhone permissions, Google consent, provider API responses, notification delivery, Bluetooth behavior, App Store acceptance, or the redistribution rights of every bundled media asset.

LuckRing integration verification on 2026-08-31:

- The focused LuckRing and localization run passed 48 tests covering framing, commands, decoding, sync progress, interaction state, persistence, deletion, and bilingual placeholders.
- The complete unsigned iOS simulator target built successfully for arm64 and x86_64.
- The complete AsterCore run executed 765 tests; 13 pre-existing Mini-Pi/AHDS issues remain outside this integration. The LuckRing and localization suites pass independently.
- Mako confirmed that a physical ring connects and returns data. Field-by-field accuracy, disconnect recovery, and a complete 24-hour recording still require the acceptance checklist before calling a model fully supported.

LuckRing wake-evidence verification on 2026-09-02:

- The focused Cenew run passed 53 tests in 10 suites, including explicit sleep termination, conservative wake evidence, refresh limits, stable spot heart rate, and diagnostic privacy.
- The complete unsigned iOS simulator target built successfully.
- The complete AsterCore run executed 781 tests in 87 suites. The 53 Cenew tests passed; the same 13 unrelated Mini-Pi/AHDS issues remain (12 reminder-fatigue expectations and one missing AHDS golden fixture).
- A paired iPhone was reachable, but a signed install was blocked by unavailable local Xcode account credentials and an unusable development certificate. The three-night observation, vendor-SDK contract, and Colmi hardware experiment remain pending and are not claimed as complete.

## Before publishing publicly

- Confirm that you have redistribution rights for every bundled image and audio file.
- Add the public privacy policy, terms, deletion instructions, and provider disclosures required for your distribution channel.
- Run an independent secret scan over the final commit and its full history.
- Test permissions and data deletion on a real iPhone using non-personal test accounts.
- Never use a production health account or reusable API key in screenshots, fixtures, issues, or CI logs.

## Network contract

`Aster/BACKEND_API.md` documents an optional compatibility contract. No backend implementation or deployment credential is included in this repository, and leaving the backend URL empty keeps that path disabled.

## Security reports

Do not include tokens, health records, screenshots of private accounts, or exploit details in a public issue. Contact the repository owner privately and rotate any exposed credential immediately.

## License

Code and documentation are provided under the MIT License except where a file or [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) says otherwise. The adapted Cenew F618/LuckRing protocol portions are CC BY 4.0. Confirm media redistribution rights before a public release.
