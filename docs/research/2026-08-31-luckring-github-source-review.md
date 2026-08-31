# LuckRing GitHub source review

Reviewed: 2026-08-31.

## Selected source

The selected implementation source is
[saksham2001/PulseLoopiOS](https://github.com/saksham2001/PulseLoopiOS), pinned
to commit `b35646d0c02329a43b447c8ef708fa9e84fc7695`. Its LuckRing code includes
framing, record decoding, startup commands, history synchronization, and tests.
The repository license is CC BY 4.0, so Aster preserves attribution and marks
adapted files separately from Aster's MIT-licensed original code.

PulseLoop's public pull request 90 reports physical TK18 validation for pairing,
battery, spot measurements, and history. That evidence improves feasibility but
does not replace validation against Mako's own ring and Aster build.

## Android cross-check

[foureight84/PulseLoopAndroid](https://github.com/foureight84/PulseLoopAndroid)
contains a Kotlin port of the same protocol family. Its documentation does not
claim an independent full hardware validation, so it is treated only as a
cross-check, not an additional source of truth.

## Explicit exclusions

- No copied APK binary or decompiled application source.
- No vendor account, cloud endpoint, analytics SDK, advertising SDK, or API key.
- No copied PulseLoop screens, branding, product images, or storage schema.
- No claim that simulator tests prove real-device behavior.

