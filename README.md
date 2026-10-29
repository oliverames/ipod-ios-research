# iPod software on iPhone: research notebook

Research snapshot: 2026-10-29. This repository tracks feasibility of running Apple's original click-wheel iPod software on a modern ARM iPhone, ideally packaged as an IPA. The target is original firmware execution; a native touch wheel may provide input, but a recreated interface is not the goal.

## What we know

- The owner has a white plastic-front iPod Video described as having the “good DAC,” and reports having the full game library.
- Exact generation (5G or 5.5G), capacity, firmware, and whether games are installed/purchased on-device or separate files are unconfirmed.
- Desktop projects demonstrate original iPod firmware emulation to varying degrees. No reviewed source establishes a working iPhone IPA for iPod Video firmware.
- A full game library does not establish emulator compatibility. Purchased titles in the leading 5.5G emulator currently fail to launch.
- No physical device has been tested in this research. Upstream statements below are claims in project documentation, not independent verification.

## Assessment

There is a plausible research path, but an iPhone app remains unproven. First identify the device and preserve a verified backup. Then reproduce a firmware boot on desktop using a copy, measure emulator architecture and constraints, and assess an iOS port, input, audio, storage, and game compatibility. A booting menu or built-in Brick is not evidence that commercial games work.

## Notes

- [Project comparison](docs/project-comparison.md)
- [Preservation checklist](docs/preservation.md)
- [Proposed architecture and staged plan](docs/plan.md)
- [Open questions](docs/open-questions.md)

## Scope and handling

Documentation and feasibility research only. No emulator implementation, device modification, firmware/game upload, or deployment has been performed. Do not place firmware, ROMs, disk images, purchased games, credentials, or extracted device data in this repository. Ownership does not authorize redistribution; use only lawful, personally sourced material and follow applicable terms and law. The preservation checklist starts with identification and backup, not firmware extraction or device modification.