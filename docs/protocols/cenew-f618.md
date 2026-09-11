# Cenew F618 / LuckRing protocol

Status: implemented from public source. Mako confirmed that Aster connected to
the physical ring and received data on 2026-08-31; field-by-field and long-run
validation remain open. Last reviewed: 2026-08-31.

## Source and scope

Aster's implementation is adapted from the LuckRing driver in
[PulseLoopiOS](https://github.com/saksham2001/PulseLoopiOS) at commit
`b35646d0c02329a43b447c8ef708fa9e84fc7695`, under CC BY 4.0. Attribution and
modification details are in `THIRD_PARTY_NOTICES.md`.

This module reads the device's documented wire values. It does not reuse the
LuckRing app, its UI, its accounts, its cloud service, or private user data.

## BLE topology

| Purpose | UUID | Direction |
| --- | --- | --- |
| Protocol service | `0000F618-0000-1000-8000-00805F9B34FB` | discovery |
| Notifications | `0000B001-0000-1000-8000-00805F9B34FB` | ring to app |
| Commands | `0000B002-0000-1000-8000-00805F9B34FB` | app to ring, without response |

The standard Heart Rate service may also be advertised. Aster uses the F618
protocol for LuckRing data because the proprietary stream carries the device's
measurement lifecycle and history records.

## Twenty-byte framing

Every packet is exactly 20 bytes. A head packet is:

```text
0      head marker, always 0
1      device type; 1 is the 618/TK18 family
2      number of continuation pages
3      rolling sequence byte
4      command: 1 send, 2 send-no-ack, 3 request, 4 ack
5      data type
6..7   CRC field; zero because the vendor protocol disables CRC here
8..9   payload length, unsigned little-endian
10..19 first ten payload bytes, zero padded
```

Each continuation uses byte 0 as a one-based page index and bytes 1 through 19
as the next payload bytes. Aster requires pages in order and discards an
incomplete frame when a new head arrives. Padding is removed using the declared
payload length.

A device-initiated `send` must be acknowledged. The ACK echoes device type,
sequence and data type, sets command 4, declares a one-byte payload, and puts
status 1 at byte 10. `ack` and `send-no-ack` frames are never acknowledged.

## Data types used by Aster

| Value | Meaning | Aster use |
| ---: | --- | --- |
| 2 | device information | firmware label |
| 3 | battery | percentage and charging flag |
| 4 / 5 | live / historical activity | steps and distance |
| 6 | sleep timeline | core/deep segments; no invented REM |
| 7 / 8 | live / historical heart rate | bpm samples |
| 9 | device settings sync | handshake status |
| 20 / 40 | live / historical oxygen | SpO2 samples |
| 24 | live heart-rate control | start/stop a spot measurement |
| 102 / 103 / 104 | user profile / language / time | startup settings |
| 109 / 111 | real-time data switch / goals | startup settings |
| 110 | MixInfo | connection startup bundle |
| 120 | pairing finished | handshake status |
| 124 / 128 | call alarm / automatic monitoring | startup settings |
| 159 | unbind | explicit Forget action |

Heart-rate and oxygen history payloads start with `[total u16][itemCount u8]`
and then use five-byte records `[unixTime u32][value u8]`. Activity records are
20 bytes: `[start u32][steps u32][distance u24 + pad][calories u24 + pad]`
`[duration u24 + pad]`. Aster initially imports steps and distance; calories
remain excluded until physical-device validation confirms their unit.

Sleep starts with `[total u16][pageCount u8]`. Each page has a valid-entry count
and 15 fixed entries of `[type u8][unixTime u32]`. Types are start (1), deep
(2), light (3), wake (4), and movement (5). Start, light, and movement map to
core sleep; deep maps to deep; wake closes the session. The protocol does not
provide REM, so Aster leaves REM absent.

All record timestamps are Unix seconds in UTC. Aster does not apply a guessed
timezone offset.

## Display capability boundary

The selected public LuckRing driver says that the vendor's larger opcode table
contains watch-face-related entries, but deliberately does not name or
implement them. It provides no watch-face opcode, asset format, transfer
sequence, integrity check, capacity limit, or model/firmware compatibility
evidence. Aster therefore cannot currently change arbitrary screen text,
images, layout, or watch faces.

The time and language values above only configure existing firmware screens.
They are not a general-purpose display channel. No display command will be
added from a guessed opcode; it requires a model-specific vendor SDK contract
or authorized, repeatable protocol evidence and physical-device validation.

## Privacy and validation boundary

- Test fixtures are synthetic and contain no captured user packets.
- Raw BLE packets are not logged in release builds.
- Imported facts stay in Aster's local encrypted state unless the user invokes
  an existing, explicit export or sync feature.
- Range checks reject impossible values instead of converting them into health
  facts.
- Simulator tests prove byte handling, not hardware compatibility. A physical
  connection and data return have been observed, while reconnect, complete
  history transfer, field accuracy, units, and long-run behavior still require
  the physical-ring acceptance checklist in the implementation plan.
