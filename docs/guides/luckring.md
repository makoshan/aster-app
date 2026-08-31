# Use a LuckRing with Aster

Status: protocol and simulator verified on 2026-08-31; physical-ring acceptance is still required.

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

Aster requests activity, sleep, heart-rate, and blood-oxygen history in sequence. A silent or unsupported stream times out and the remaining streams continue, instead of leaving the whole sync stuck.

## Measurements and data meaning

- **Measure heart rate** and **Measure blood oxygen** start spot measurements on the ring. The current screen intentionally has no Aster-generated health estimate.
- Aster accepts only firmware-returned values in conservative ranges. Invalid and zero filler values are discarded.
- Activity imports steps and distance. Calorie values are not imported until their unit is confirmed on hardware.
- Sleep imports core and deep intervals. This protocol has no REM stage, so Aster leaves REM absent instead of inventing a value or recording zero.
- Device timestamps are interpreted as Unix seconds in UTC; Aster does not apply a guessed offset.
- These measurements are wellness information, not diagnosis or medical-device output.

## Privacy and deletion

During setup, Aster sends age, sex, height, weight, time, language, and step goal directly to the ring so its firmware can calculate its own values. That Bluetooth exchange is local and does not contact the Internet.

Aster persists normalized results in its existing encrypted local state. It does not persist raw BLE packets, scan advertisements, or device traffic logs. The only unencrypted preference is a per-device UUID flag recording that the first-pair handshake completed; it contains no health value or account credential.

Tap **Forget ring and delete data** to send an unbind request, disconnect, remove the first-pair flag, and delete locally stored LuckRing facts. Existing explicit Aster export or sync actions have their own data boundary; enabling one should be treated as a separate user decision.

## Troubleshooting

- **No devices appear:** charge the ring, move it near the iPhone, stop the vendor app, verify Bluetooth permission in iOS Settings, then scan again.
- **The device appears but cannot connect:** forget it in the other app, disable Bluetooth on nearby phones that may reconnect automatically, and retry.
- **Connected but no history appears:** wear the ring long enough to create records, tap Sync history, and wait for the status to return to Connected.
- **One metric stays empty:** the firmware may not expose that stream, or it may need to be enabled by the startup monitoring command. Record the model and firmware version before opening an issue.
- **Times look wrong:** do not correct stored packets manually. Report the phone timezone, ring firmware, displayed time, and expected time without attaching private health history.

Do not post raw personal captures, health exports, API keys, or account screenshots in a public issue.

## Physical-device acceptance checklist

Record the ring model, firmware version, iPhone model, iOS version, and observation date. Use synthetic or disposable test data where possible.

- [ ] Scanning finds only a device that advertises F618.
- [ ] First connection reaches Connected without the vendor app running.
- [ ] Disconnect and reconnect work without repeating first-pair setup.
- [ ] Battery percentage and charging state agree with an observable device state.
- [ ] Firmware version is stable across reconnects.
- [ ] A spot heart-rate measurement completes and produces a plausible firmware value.
- [ ] A spot oxygen measurement completes and produces a plausible firmware value.
- [ ] History sync completes when all four streams have records.
- [ ] History sync also completes when one stream is empty.
- [ ] Repeating history sync does not duplicate records.
- [ ] Steps and sleep dates align with the phone's calendar day.
- [ ] Sleep contains only core/deep stages and never fabricates REM.
- [ ] Forget removes LuckRing data locally and the ring can be paired again.
- [ ] No raw BLE packet or personal profile appears in logs.

Only after this checklist passes should that exact model and firmware combination be listed as tested.

## Developer references

- Wire format: [`docs/protocols/cenew-f618.md`](../protocols/cenew-f618.md)
- Source review: [`docs/research/2026-08-31-luckring-github-source-review.md`](../research/2026-08-31-luckring-github-source-review.md)
- Attribution: [`THIRD_PARTY_NOTICES.md`](../../THIRD_PARTY_NOTICES.md)
- Implementation plan and acceptance boundary: [`docs/plans/2026-08-30-luckring-cenew-band-integration.md`](../plans/2026-08-30-luckring-cenew-band-integration.md)
