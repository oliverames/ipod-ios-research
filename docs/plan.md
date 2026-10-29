# Proposed architecture and staged feasibility plan

Everything here is proposed; no emulator implementation exists in this repository.

## Working hypothesis

Run Apple's original iPod Video firmware on iPhone, ideally in an IPA. Firmware rendering and behavior would remain in the emulator; a native touch surface could translate gestures into click-wheel and button input. This is different from a new interface that resembles the iPod UI.

## Stages and gates

1. **Identify and preserve.** Confirm 5G vs 5.5G, capacity, model, firmware, and where games live; create and verify a backup. Gate: device identity and recoverable source copy.
2. **Reproduce upstream desktop behavior.** Review current upstream instructions and run the closest matching emulator with a disposable copy of lawful source material. Record host, revision, boot result, and limitations. Gate: repeatable boot and compatibility baseline.
3. **Map the runtime.** Inspect CPU/SoC assumptions, memory, timing, display/audio paths, input, storage, and platform dependencies. Gate: plausible iOS-compatible execution path with measured costs.
4. **Prototype iPhone input and rendering.** Test gesture mapping, button semantics, display scaling, and lifecycle on an iPhone-targeted prototype. Menu interaction alone is not complete compatibility. Gate: stable on-device menu interaction.
5. **Audio and storage.** Assess audio path, latency, formats, persistence, and safe import model. Gate: repeatable music playback and state persistence without modifying the source device.
6. **Commercial games.** Evaluate only after firmware baseline and preservation are sound. Identity/DRM and purchased-title launch failures are unresolved. Gate: specific titles work lawfully from a private test copy; do not infer library-wide support from Brick or one title.
7. **Packaging.** After technical gates, define signing, distribution, privacy, and support constraints for an IPA. This note authorizes no deployment or distribution.

## Risks and unknowns

- Exact hardware generation is not identified.
- Desktop emulators document feature gaps; iPhone performance is unknown.
- Firmware and commercial games may depend on hardware behavior, identity, or DRM not reproduced by an emulator.
- Audio, USB/sync, persistence, and long-term compatibility are unproven for the target.
- No claim is made about whether JIT, jailbreak, or a particular entitlement is required; this needs current platform-specific evidence.