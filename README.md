# iPod Simulator

A Mac app, written in Swift, that runs Apple's own iPod software. It emulates the hardware of the iPod Video, and the menus, clock, player and built-in games on screen are Apple's firmware running unmodified. Nothing here recreates the interface.

It supports the fifth-generation iPod of 2005 (5G) and the enhanced model of 2006 (5.5G), both with software 1.3. The iPod classic is [not possible yet](docs/open-questions.md).

## Use it

[Download the latest version](https://github.com/oliverames/ipod-ios-research/releases/latest), open the disk image and drag iPod Simulator to Applications. It needs a Mac with Apple silicon and macOS 27.

To build it yourself, with Xcode installed:

```sh
scripts/build-app.sh
open ".build/iPod Simulator.app"
```

The assistant downloads the iPod software from Apple, creates an iPod and copies music from a folder you choose. Your files are only read, never changed. Songs without a cover of their own get it from the album's folder or from the Mac's Music app, which asks for permission the first time.

| iPod | Mac |
| --- | --- |
| Turn the wheel | Two-finger scroll, or Up and Down |
| Select | Click, or Return |
| Menu | Esc or Delete |
| Play/Pause | Space |
| Previous, Next | Left, Right |

Hold a key to hold the button. You can also click and drag on the iPod's own wheel. View > Hide Wheel leaves a larger screen and brings up playback buttons. The title bar and controls hide while you use the iPod; move the pointer to bring them back. Command-S saves a picture of the iPod's screen.

## What works

Music (MP3, AAC, Apple Lossless), artwork, playlists, podcasts, audiobooks, photos and slideshows, movies (H.264, MPEG-4), contacts, calendars, notes, settings, suspend and resume. Purchased games are listed, but the firmware refuses to open them, and this project does not work around their copy protection. The [worklog](docs/worklog.md) has the details and known gaps.

## Layout

- `Sources/IPodCore`: the emulator, with no Mac dependencies
- `Sources/IPodLibrary`: the disk, databases and thumbnails an iPod expects
- `Sources/IPodImport`: copying from folders on the Mac
- `Sources/MacApp`: the app
- `Sources/ipodsim`, `Sources/ipodfiles`: command line tools for running and filling an iPod
- `scripts/capture`: tools that take pictures of the interface

The tests cover the core and the library, need no firmware, and run on GitHub: `sh scripts/check.sh`. `scripts/release.sh` makes the signed and notarized download.

More: [how it works and what it simplifies](docs/emulator.md), [plan and decisions](docs/plan.md), [open questions](docs/open-questions.md), and the [October research](docs/project-comparison.md) that came first.

## Handling

Firmware, disk images, games, screenshots and personal data stay out of this repository. The app gets firmware only from Apple.

## Credits

Written from the public hardware research of [Rockbox](https://www.rockbox.org), iPodLinux, [ipod-emulator](https://github.com/siggifly/ipod-emulator), [clicky](https://github.com/daniel5151/clicky) and [qemu-ipod-classic](https://github.com/davidmonterocrespo24/qemu-ipod-classic). [VirtualBuddy](https://github.com/insidegui/VirtualBuddy) was a design reference for the library window. No code from these projects is included.

iPod is a trademark of Apple Inc. This project is not affiliated with Apple.

## Licence

[MIT](LICENSE). It covers this project's code only, not Apple's software.
