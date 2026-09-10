# LuckRing / TK18 local BLE protocol

Observation date: **2026-09-11**. This is a public-source adaptation, not a
private capture or a clean-room claim. No Aster device/firmware was observed.
All field units, clock behavior, pairing, and transfer completion still need
confirmation on Mako's actual band. Tests use fabricated values only.

Source: [PulseLoopiOS](https://github.com/saksham2001/PulseLoopiOS/tree/b35646d0c02329a43b447c8ef708fa9e84fc7695),
commit `b35646d0c02329a43b447c8ef708fa9e84fc7695`, by saksham2001 and PulseLoop
contributors, licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
Reviewed public files: `PulseLoop/RingProtocol/LuckRingProtocol.swift`,
`LuckRingEncoder.swift`, `LuckRingDecoder.swift`, `LuckRingHistorySync.swift`.
Aster changes: stricter bounds, pure Swift event state, P0 scope, hard timeout,
deduplication, and retention of unconfirmed raw units/stages. See
[THIRD_PARTY_NOTICES](../../THIRD_PARTY_NOTICES.md). No UI, assets, or unrelated
drivers were adapted. Upstream's own underlying research is not an Aster
observation; no private device capture or vendor binary was consulted here.

## GATT

| Role | UUID |
| --- | --- |
| Service | `0000F618-0000-1000-8000-00805F9B34FB` |
| Notify | `0000B001-0000-1000-8000-00805F9B34FB` |
| Write | `0000B002-0000-1000-8000-00805F9B34FB` |

Only this service is scanned and only these characteristics are used. Aster
uses the system peripheral UUID for association, never a MAC address.

## 20-byte framing

Every packet is exactly 20 bytes. Head offsets: `0=0`, `1=PID` (initial 1),
`2=continuation count`, `3=sequence`, `4=command low nibble`, `5=data type`,
`6..7=unused CRC (outbound zero)`, `8..9=payload length u16 LE`,
`10..19=first 10 payload bytes`. A continuation contains a one-based page index
at offset 0 and the next 19 payload bytes at offsets 1..19. Last packet is
zero-padded; padding is excluded from decoded payload.

Continuation count must equal `ceil(max(length-10,0)/19)`. Maximum payload is
4855 bytes (255 continuations). Short/oversize packets, missing head, skipped
or repeated continuation index, invalid command, and inconsistent lengths
reset assembly with an error. A fresh valid head replaces an unfinished frame.

Commands: SEND=1, SEND_NO_ACK=2, REQUEST=3, ACK=4. ACK each SEND, including
retransmissions, echoing PID/sequence/data type with command 4 and payload `[1]`.
Never ACK an ACK or SEND_NO_ACK. Incoming ACK is receipt of a request, **not**
completion of history. Requests have empty payload and a wrapping UInt8 sequence.

## Requests and record layouts

| Request/response data type | Layout |
| --- | --- |
| 2 device information | At least 6 bytes; firmware text is bytes 1..5 joined with dots |
| 5 activity history | Header then 20-byte records |
| 8 heart history | Header then 5-byte records |
| 40 oxygen history | Header then 5-byte records |
| 6 sleep history | Header then 76-byte pages |

History header: `total u16 LE`, `items u8`. Total is retained as a wire fact,
not used as an invented completion marker. Exact payload length must match
`3 + items * stride`. All integers are little endian.

Activity record offsets: start time u32 at 0, steps u32 at 4, distance u24 at
8 (pad at 11), calories u24 at 12 (pad at 15), duration u24 at 16 (pad at 19).
Aster retains distance/calories as **raw integers**, not meters/kcal, until
physical confirmation. Duration is not currently projected.

Heart and oxygen record: time u32 at 0, one-byte value at 4. Public upstream
interprets these as bpm and percent. Zero is missing, not a physiological
sample. Range and timestamp validation occurs in the band health mapper;
ordinary heart rate must never become resting heart rate. HRV/stress and all
other opcodes are excluded from this decoder and cannot become clinical HRV.

Sleep page: valid entry count u8 (0..15), then 15 fixed five-byte slots
`[type u8][time u32 LE]`, including padding slots. Upstream names types 1=start,
2=deep, 3=light, 4=wake/end, 5=movement. Aster preserves raw types without
converting start/movement/unknown to light sleep. Each segment runs to the
next timestamp; wake-to-next-session gaps are excluded. Backward/equal times
are rejected. A final entry alone has no inferred duration. Stage units and
night aggregation are not device-verified.

Upstream treats timestamps as **UTC Unix seconds**, not local wall-clock
seconds. Aster follows this without offset correction. Synthetic fixtures
start at `2026-01-02T03:04:05Z`; subsequent samples/segments use explicit
synthetic offsets. No actual timezone/firmware clock has been confirmed.

## Serial synchronization and limitations

Order: device information → activity → heart → oxygen → sleep. Upstream
explicitly states that there is **no cursor or end-of-transfer marker**. It
settles a stream after 1.5 seconds without another matching data frame. Aster
retains that heuristic, with a hard 12-second timeout per command. No response
is a failure, not successful empty history. A structurally valid zero-item
response is empty history and settles normally. Header totals are not treated
as a device-confirmed completion count. A new matching frame re-arms settle;
identical retransmissions only receive another ACK. Record identity also
prevents repeats with different envelope sequences from producing duplicates.

The settle delay needs device tuning; a late frame after settling does not
prove a complete download. Timeout/disconnect/malformed data cannot announce
sync success. Partially received data is not evidence of full transfer. Valid partial records
can be saved with `isComplete=false` and an explicit incomplete-sync status.

This minimal read path does not change the band clock/profile/goals, enable
auto-monitoring, or send upstream's MixInfo binding bundle. Whether a factory
fresh device requires those writes is unverified. No account, cloud request,
destructive history clearing, OTA, blood pressure, glucose, or ECG is included.

## Synthetic fixtures

`AsterCore/Tests/AsterCoreTests/Fixtures/Cenew/manifest.json` lists four fabricated
frame sets: heart 60/72, oxygen 96/98, steps 1234, and a short artificial sleep
timeline. Fixed numbers were encoded directly from the public byte layouts.
They are not redacted captures and contain no real health records or device
identity. Tests assert framing, records, failure behavior and serial timing;
none establish physical BLE compatibility or 24-hour stability.

Sleep projection preserves only publicly named deep/light stage intervals.
Absent stages stay absent; there is no band sleep score, whole-night daily
sleep total or inferred bedtime/wake evidence. These limits also apply to
Aster's AI and briefing evidence paths.
