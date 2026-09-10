# Third-party notices

Aster-original code remains under the repository's MIT license. The following
files adapt **PulseLoopiOS**, by **saksham2001 and PulseLoop contributors**, under
**Creative Commons Attribution 4.0 International (CC BY 4.0)**:

- `AsterCore/Sources/AsterCore/CenewBandProtocol.swift`
- `AsterCore/Sources/AsterCore/CenewBandStateMachine.swift`
- `Aster/Aster/CenewBandService.swift`

Upstream: https://github.com/saksham2001/PulseLoopiOS

Pinned revision: `b35646d0c02329a43b447c8ef708fa9e84fc7695`

Source files: `PulseLoop/RingProtocol/LuckRingProtocol.swift`,
`LuckRingDecoder.swift`, `LuckRingHistorySync.swift`, and the transport flow in
`LuckRingDriver.swift` / `LuckRingCoordinator.swift`.

License: https://creativecommons.org/licenses/by/4.0/

Upstream license text:
https://github.com/saksham2001/PulseLoopiOS/blob/b35646d0c02329a43b447c8ef708fa9e84fc7695/LICENSE

Changes made by Aster (2026-09-11): pure Swift framing and record types, strict
length/range validation, bounded P0 history reads, event-driven serial queue,
12-second timeout and duplicate suppression, explicit device selection and
CoreBluetooth restoration, and an Aster local encrypted persistence sink.
Unconfirmed distance/calories and sleep markers remain raw. No upstream UI,
images, assets, unrelated drivers or vendor SDK binaries are included.

Protocol documentation and fabricated test fixtures derive their byte layouts
from those public sources, with this same attribution. No endorsement by
PulseLoop contributors, LuckRing, or Cenew is implied.
