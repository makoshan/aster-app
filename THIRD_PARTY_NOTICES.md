# Third-party notices

## PulseLoop LuckRing protocol work

Parts of Aster's Cenew F618/LuckRing support are adapted from the LuckRing
implementation in [PulseLoopiOS](https://github.com/saksham2001/PulseLoopiOS),
created by Saksham Bhutani and contributors.

- Upstream commit: `b35646d0c02329a43b447c8ef708fa9e84fc7695`
- Upstream license: [Creative Commons Attribution 4.0 International](https://creativecommons.org/licenses/by/4.0/)
- Upstream files used as references:
  - `PulseLoop/RingProtocol/LuckRingProtocol.swift`
  - `PulseLoop/RingProtocol/LuckRingDecoder.swift`
  - `PulseLoopTests/LuckRingProtocolTests.swift`
  - `PulseLoopTests/LuckRingDecoderTests.swift`

Aster's adapted files are identified in their source headers. Changes include
renaming the public API, removing PulseLoop-specific UI and persistence types,
adding explicit malformed-packet errors, using Swift Testing, and mapping only
firmware-returned facts into Aster's local health models.

Those adapted portions remain available under CC BY 4.0. The rest of Aster is
licensed under the repository's MIT license unless a file says otherwise.

