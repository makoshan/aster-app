# Use a LuckRing with Aster

Status: protocol and simulator verification completed on 2026-08-31. Mako confirmed a real ring connected and returned data that day. Field-by-field accuracy, disconnect recovery, and a complete 24-hour recording still require the checklist below.

## What this integration is

Aster talks directly to compatible rings over Bluetooth Low Energy. It does not need the original LuckRing APK, a vendor login, a vendor cloud connection, an API key, or a binary SDK.

The current adapter targets the Cenew F618 protocol family:

- Service: `F618`
- Ring-to-app notifications: `B001`
- App-to-ring writes: `B002`

A product name alone is not proof of compatibility. The real device must expose these Bluetooth identifiers and pass the checklist below.

## Connect and sync

1. Build and install Aster on a physical iPhone. Bluetooth Low Energy ring behavior cannot be validated in the simulator.
2. Charge the ring and keep it close to the phone. Close any other app currently connected to it.
3. In Aster, open **Settings → Data Sources → LuckRing**.
4. Tap **Scan for rings**. iOS asks for Bluetooth permission only after this action.
5. Select the ring from the list.
6. Wait for the status to move from Connecting to Syncing and then Connected.
7. Confirm that battery or firmware appears. Use **Sync history** to repeat the four-stream history pass.

Aster remembers the UUID of the last successfully connected device. **Reconnect last ring** is still a user-initiated action and does not start background scanning. The screen shows the current item and data type while Aster requests activity, sleep, heart-rate, and blood-oxygen history in sequence. A silent or unsupported stream times out and the remaining streams continue, instead of leaving the whole sync stuck.

While Aster remains active and the ring stays connected, it refreshes history no more than once every 30 minutes. Opening the LuckRing management screen checks the same rate limit. This is an in-app refresh policy, not a promise that iOS will keep the app running in the background.

The management screen can show two conservative wake facts. **The ring recorded that sleep ended** requires the firmware's explicit type-4 end marker. **Activity followed the end of sleep** additionally requires a non-zero activity bucket within 90 minutes. Neither label confirms that the wearer stood up or left bed; an incomplete history stream never becomes wake evidence.

## Measurements and data meaning

- **Measure heart rate** and **Measure blood oxygen** start spot measurements on the ring. Heart rate discards the first five seconds and is saved only after at least six readings form a stable cluster. A three-second gap after a valid heart-rate sample is treated as lost contact. If no valid completion arrives within 60 seconds, Aster sends Stop, reports a timeout, and allows a retry. This interaction filter does not change imported historical heart rate, and the screen intentionally has no Aster-generated health estimate.
- Aster accepts only firmware-returned values in conservative ranges. Invalid and zero filler values are discarded.
- Activity imports steps and distance. Calorie values are not imported until their unit is confirmed on hardware.
- Sleep imports core and deep intervals. This protocol has no REM stage, so Aster leaves REM absent instead of inventing a value or recording zero.
- Device timestamps are interpreted as Unix seconds in UTC; Aster does not apply a guessed offset.
- These measurements are wellness information, not diagnosis or medical-device output.

## Privacy and deletion

During setup, Aster sends age, sex, height, weight, time, language, and step goal directly to the ring so its firmware can calculate its own values. That Bluetooth exchange is local and does not contact the Internet.

Aster persists normalized results in its existing encrypted local state. It does not persist raw BLE packets, scan advertisements, or device traffic logs. Its only unencrypted preferences are the device UUID and its first-pair-completed flag, used for a user-initiated reconnect and to avoid repeating pairing. They contain no advertised device name, health value, or account credential.

**Export connection diagnostics** creates a temporary JSON file only after the user taps the button. It contains an allowlisted 200-entry in-memory operational log: app/system/firmware versions, generic connection and sync stages, event counts, durations, and error categories. It excludes device identifiers, advertised names, raw packets, health values, profile fields, and API configuration. The in-memory log is not written into Aster's health state, and the temporary file is removed after the share sheet closes.

Tap **Forget ring and delete data** to send an unbind request, disconnect, remove the first-pair flag, and delete locally stored LuckRing facts. Existing explicit Aster export or sync actions have their own data boundary; enabling one should be treated as a separate user decision.

## Ring display and watch faces

Aster currently **cannot change text, images, layout, or watch faces on this ring's display**. The public PulseLoop LuckRing driver notes that the vendor's complete opcode table contains watch-face-related capabilities, but it does not publish their opcodes, file format, packet transfer, validation, or compatibility with this model. The verified F618 commands currently cover time, language, goals, pairing, health data, and measurement control.

Aster therefore does not guess or send display commands. A safe implementation requires either a vendor SDK that explicitly supports the exact model and firmware with a documented watch-face API, or authorized and repeatable evidence for the transfer protocol and file format. Setting the ring's clock is not evidence that arbitrary screen content can be customized.

## Troubleshooting

- **No devices appear:** charge the ring, move it near the iPhone, stop the vendor app, verify Bluetooth permission in iOS Settings, then scan again.
- **The device appears but cannot connect:** forget it in the other app, disable Bluetooth on nearby phones that may reconnect automatically, and retry.
- **Connected but no history appears:** wear the ring long enough to create records, tap Sync history, and wait for the status to return to Connected.
- **One metric stays empty:** the firmware may not expose that stream, or it may need to be enabled by the startup monitoring command. Record the model and firmware version before opening an issue.
- **Times look wrong:** do not correct stored packets manually. Report the phone timezone, ring firmware, displayed time, and expected time without attaching private health history.
- **A connection problem needs investigation:** use **Export connection diagnostics** and review the JSON before sharing it. It is designed to omit health and identity fields, but sharing remains an explicit user decision.

Do not post raw personal captures, health exports, API keys, or account screenshots in a public issue.

## Physical-device acceptance checklist

Record the ring model, firmware version, iPhone model, iOS version, and observation date. Use synthetic or disposable test data where possible.

- [ ] Scanning finds only a device that advertises F618.
- [ ] First connection reaches Connected without the vendor app running.
- [ ] Disconnect and reconnect work without repeating first-pair setup.
- [ ] Reconnect last ring selects the same device and does not connect to another nearby F618 device.
- [ ] Battery percentage and charging state agree with an observable device state.
- [ ] Firmware version is stable across reconnects.
- [ ] A spot heart-rate measurement completes and produces a plausible firmware value.
- [ ] A spot oxygen measurement completes and produces a plausible firmware value.
- [ ] Cancelling or timing out a measurement still allows the next measurement to start.
- [ ] History sync completes when all four streams have records.
- [ ] History sync also completes when one stream is empty.
- [ ] Repeating history sync does not duplicate records.
- [ ] Steps and sleep dates align with the phone's calendar day.
- [ ] Sleep contains only core/deep stages and never fabricates REM.
- [ ] Forget removes LuckRing data locally and the ring can be paired again.
- [ ] No raw BLE packet or personal profile appears in logs.

Only after this checklist passes should that exact model and firmware combination be listed as tested.

Current signed-install and three-night wake-evidence status is recorded in
[`docs/validation/luckring-wake-evidence.md`](../validation/luckring-wake-evidence.md).

## Developer references

- Wire format: [`docs/protocols/cenew-f618.md`](../protocols/cenew-f618.md)
- Source review: [`docs/research/2026-08-31-luckring-github-source-review.md`](../research/2026-08-31-luckring-github-source-review.md)
- Attribution: [`THIRD_PARTY_NOTICES.md`](../../THIRD_PARTY_NOTICES.md)
- Implementation plan and acceptance boundary: [`docs/plans/2026-08-30-luckring-cenew-band-integration.md`](../plans/2026-08-30-luckring-cenew-band-integration.md)
