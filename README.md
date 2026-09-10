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
- Reverse-engineering material, APK/XAPK files, captures, logs, credentials, OAuth plist files, exported apps, and build output.
- Personal Apple team IDs, bundle IDs, Google OAuth client IDs, private domains, Tailnet hosts, LAN addresses, and API values.

## Dependencies and external services

There are no third-party SDKs, binary frameworks, CocoaPods, or external Swift Package Manager dependencies. The app uses Apple platform frameworks such as SwiftUI, HealthKit, Vision, CryptoKit, Keychain, EventKit, CoreBluetooth, CloudKit, and AuthenticationServices.

“No third-party SDK” does not mean “no third-party network service.” Optional features can call public HTTP APIs directly:

| Service | When contacted | Data sent | Default |
| --- | --- | --- | --- |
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

Code and documentation are provided under the MIT License; see [LICENSE](LICENSE). Confirm media redistribution rights before a public release.

### Experimental local LuckRing / TK18 integration

Aster includes an attributed adaptation of PulseLoop's LuckRing protocol under
CC BY 4.0; Aster-original code remains MIT. See [third-party notices](THIRD_PARTY_NOTICES.md).
This is a CoreBluetooth implementation, not a closed vendor SDK. Select the
LuckRing row in Profile → data sources, scan, choose a device, then connect.
Activity, heart/oxygen history and public-source deep/light sleep intervals
are saved through Aster's encrypted local state. Distance/calorie units remain
unconfirmed and are not shown as metres/kcal. No vendor login/cloud is needed
by this implementation; raw BLE frames are never persisted.

**Validation as of 2026-09-11:** public source pinned at
`b35646d0c02329a43b447c8ef708fa9e84fc7695` and synthetic protocol tests only.
No Aster-verified device model, firmware or field units; TK18/F618 is the intended
protocol family, not a certified compatibility claim. Factory-fresh binding,
actual BLE sync, offline operation, restoration and 24-hour wear remain unverified.
See [protocol facts and limitations](docs/protocols/cenew-f618.md) and
[local data/deletion](docs/privacy/luckring-band-data.md). Future proprietary
SDK integration must keep binaries outside this public repository.
