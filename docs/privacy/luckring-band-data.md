# LuckRing local data and privacy

Reviewed 2026-09-11. This documents implemented software behavior, not a
real-device or network-instrument acceptance result.

```
LuckRing → BLE F618 → CenewBandService → CenewBandProtocol
         → BandHealthSnapshot → AsterState → existing encrypted local state file
```

The integration uses Apple CoreBluetooth only. There is no LuckRing login,
vendor API, advertisement SDK, analytics upload, or Bugly dependency. The
service has no network client. Existing optional Aster AI/export features are
separate user-controlled flows; this is not a claim that the entire app can
never use a network.

Bluetooth permission allows discovery and connection to the device explicitly
selected by the user. Nearby devices are listed by signal strength and system
identifier suffix. No automatic selection of a similarly named band occurs.
The selected `CBPeripheral.identifier` is kept in this app's UserDefaults;
no MAC address is used. Health records, source and sample timestamps are saved
through the existing encrypted state store. Failed storage is shown separately
from BLE failure, and last saved sync advances only after successful storage.

Raw BLE frames are held transiently for reassembly and deduplication, then
released at completion/disconnection. They are not logged, stored, exported,
or placed in CloudKit. Diagnostics contain only status/length, not payloads,
health readings, names or device identifiers. Cloud sync uses the existing
`PortableProfile` allow-list, which contains neither band snapshots nor health
history. The band feature adds no location, account or networking permission.
The app already has permissions for unrelated features; those are unchanged.

“Forget device” disconnects, stops reconnection and deletes the local device
association. Saved health history remains. The existing Settings → delete all
personal data action also forgets the band and deletes the encrypted local
records. Forgetting does not factory-reset the band or erase its own memory.

The remembered device may reconnect after an unexpected disconnect; explicit
disconnect cancels that intent for the running session. Launch may restore a
remembered association. CoreBluetooth state restoration is implemented but
not device-tested. No continuous background or terminated-app guarantee is made.

Public-source heart/oxygen interpretations are provisional bpm/percent; zero
and out-of-range readings are omitted. Activity zero is retained distinctly
from missing, but daily projection requires positive steps. Distance/calories
are not assigned confirmed units. Only deep/light sleep intervals are mapped;
start/movement markers never become invented sleep stages. Ordinary heart
rate and vendor HRV/stress scores never become resting heart rate or HRV ms.

If a later history type times out or the link fails, previously decoded valid
records may be saved with `isComplete=false`; the screen explicitly says the
sync is incomplete. This does not advance the full-sync timestamp. Rejected
record counts are retained without retaining the rejected health values.

Sleep is currently a partial observation: missing REM/awake is unknown, not
zero. Band stage fragments have no quality score, are not written as whole-night
daily sleep/recovery inputs, and are excluded from AI total-sleep/time-in-bed
and inferred bedtime/wake-time evidence, briefing totals, and wake/end timeline
events. The device page shows the actual returned deep/light intervals only.
