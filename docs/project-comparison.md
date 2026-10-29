# Project comparison

Reviewed 2026-10-29. These are upstream documentation claims, not tests conducted for this notebook. “iPhone support” means a documented working iPhone application, not merely ARM code or an unrelated iOS guest.

| Project | Documented target and state | Relevance and limits |
| --- | --- | --- |
| [siggifly/ipod-emulator](https://github.com/siggifly/ipod-emulator) | Actual 5.5G firmware; desktop macOS/Linux/Windows; boots menus and built-in Brick; described as alpha. | Closest match to the described iPod Video. README describes firmware download and optional own dump. No documented iPhone app, audio, or USB. [Known bugs](https://github.com/siggifly/ipod-emulator/blob/dev/KNOWN-BUGS.md#purchased-titles-do-not-launch) says purchased titles fail even with matching identity. Brick is not evidence of commercial title support. |
| [davidmonterocrespo24/qemu-ipod-classic](https://github.com/davidmonterocrespo24/qemu-ipod-classic) | QEMU-based actual 6G retailOS and 5G support, documented for Linux/WSL. Menus/player boot; MP3 decode is host-side, output WAV. | Different generations and host environment. README reports elapsed-time/resume/track-switching problems. QEMU-iOS ancestry is not evidence of an iPhone app. Physical 6G dump/decryption instructions are not procedures for this user's device. |
| [daniel5151/clicky](https://github.com/daniel5151/clicky) | Actual 4G grayscale RetailOS; desktop and very-WIP web frontend. | Useful firmware emulation reference, different generation. No validated iPhone release. |
| [Olsro/iPodClickWheelRecomps](https://github.com/Olsro/iPodClickWheelRecomps) | Six game recompilations for modern platforms; project mentions Mini Golf on Android/Switch. | Adjacent preservation effort, not full RetailOS emulation or proof of iPhone or complete-library compatibility. |
| [xXJSONDeruloXx/fliwheel](https://github.com/xXJSONDeruloXx/fliwheel) | High-level game implementation without RetailOS. | Not equivalent to running original firmware. |
| [j0shua-SYSON/S5LBox](https://github.com/j0shua-SYSON/S5LBox) | Interpreter/no-JIT iPhone OS 3.1.3-on-iPhone precedent. | Guest is iPhone 3G software, not click-wheel iPod firmware; proves neither feasibility nor impossibility here. |
| [UTM iOS installation notes](https://docs.getutm.app/installation/ios/) | UTM documentation for iOS. | General context only; no claim here that JIT or jailbreak is mandatory for the proposed guest. |

## Model identification references

- [Apple: Identify your iPod model](https://support.apple.com/en-au/103823)
- [Apple 2006 iPod announcement](https://www.apple.com/newsroom/2006/09/12Apple-Introduces-the-New-iPod/)

Apple's model information distinguishes the 2005 fifth-generation 30/60 GB family from the late-2006 enhanced (“5.5G”) 30/80 GB family; Search is one clue for late-2006 models. Confirm with model number and capacity rather than appearance or a single menu feature.