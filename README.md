<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="iPod Simulator icon">
</p>

<h1 align="center">iPod Simulator</h1>

<p align="center">
  <strong>The iPod Video, running Apple's original software on your Mac</strong>
</p>

<p align="center">
  <code>macOS 27</code> &bull;
  <code>Apple silicon</code> &bull;
  <code>iPod 5G and 5.5G</code> &bull;
  <code>Swift</code>
</p>

<p align="center">
  <a href="https://github.com/oliverames/ipod-simulator/releases/latest"><img src="https://img.shields.io/github/v/release/oliverames/ipod-simulator?style=flat-square&color=f5a542" alt="Latest release"></a>
  <a href="https://github.com/oliverames/ipod-simulator/actions/workflows/tests.yml"><img src="https://img.shields.io/github/actions/workflow/status/oliverames/ipod-simulator/tests.yml?branch=main&style=flat-square&label=tests" alt="Tests"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-f5a542?style=flat-square" alt="License: MIT"></a>
  <a href="https://www.buymeacoffee.com/oliverames"><img src="https://img.shields.io/badge/Buy_Me_a_Coffee-support-f5a542?style=flat-square&logo=buy-me-a-coffee&logoColor=white" alt="Buy Me a Coffee"></a>
</p>

---

iPod Simulator puts an iPod Video on your Mac, with a click wheel you can turn and your own music on it. The menus, clock, player and built-in games on its screen are Apple's own firmware, running unmodified.

It supports the fifth-generation iPod of 2005 (5G) and the enhanced model of 2006 (5.5G), both with software 1.3.

## Why this exists

Look-alike iPods copy the menus. This one emulates the hardware and lets Apple's software do the rest, so the lists scroll, the wheel speeds up and the screens behave as the original firmware decides. As the players themselves wear out, that is a way to keep using the real thing and to study how it worked.

## Get started

1. [Download the latest version](https://github.com/oliverames/ipod-simulator/releases/latest). It needs a Mac with Apple silicon and macOS 27.
2. Open the disk image and drag iPod Simulator to Applications.
3. Open it and click New iPod. The assistant downloads the iPod software from Apple, creates an iPod and copies music from a folder you choose. A **Preserved games** step can download the Clickwheel Games Preservation Project archive from GitHub or set up games from a folder you already have.

Your files are only read, never changed. Songs without a cover of their own get it from the album's folder or from the Mac's Music app, which asks for permission the first time.

## Controls

| iPod | Mac |
| --- | --- |
| Turn the wheel | Two-finger scroll, or Up and Down |
| Select | Click, or Return |
| Menu | Esc or Delete |
| Play/Pause | Space |
| Previous, Next | Left, Right |

Hold a key to hold the button. You can also click and drag on the iPod's own wheel. View > Hide Wheel leaves a larger screen and brings up playback buttons. The title bar and controls hide while you use the iPod; move the pointer to bring them back. Command-S saves a picture of the iPod's screen.

## What works

| Area | What you get |
| --- | --- |
| Music | MP3, AAC and Apple Lossless, with album covers, playlists, podcasts and audiobooks |
| Video | H.264 and MPEG-4 movies, checked on the 5.5G only |
| Photos | Albums and slideshows, checked on the 5.5G only |
| Extras | Contacts, calendars, notes and the built-in games |
| The iPod itself | Settings, suspend and resume, a black or white finish |

**Not working:**

- **Games bought from the iTunes Store** are listed, but the firmware refuses to open them. This project does not work around their copy protection.
- **The iPod classic** is [not possible yet](docs/open-questions.md), because its software is encrypted with a key inside the chip.

The [worklog](docs/worklog.md) has the details and known gaps.

## Build it yourself

With Xcode installed:

```sh
scripts/build-app.sh
open ".build/iPod Simulator.app"
```

- `Sources/IPodCore`: the emulator, with no Mac dependencies
- `Sources/IPodLibrary`: the disk, databases and thumbnails an iPod expects
- `Sources/IPodImport`: copying from folders on the Mac
- `Sources/MacApp`: the app
- `Sources/ipodsim`, `Sources/ipodfiles`: command line tools for running and filling an iPod
- `scripts/capture`: tools that take pictures of the interface

The tests cover the core and the library, need no firmware, and run on GitHub: `sh scripts/check.sh`. `scripts/release.sh` makes the signed and notarized download.

More: [how it works and what it simplifies](docs/emulator.md), [plan and decisions](docs/plan.md), [open questions](docs/open-questions.md), and the [October research](docs/project-comparison.md) that came first.

## Apple's software and your files

Firmware, disk images, games, screenshots and personal data stay out of this repository. The app gets firmware only from Apple.

## Credits

Written from the public hardware research of [Rockbox](https://www.rockbox.org), iPodLinux, [ipod-emulator](https://github.com/siggifly/ipod-emulator), [clicky](https://github.com/daniel5151/clicky) and [qemu-ipod-classic](https://github.com/davidmonterocrespo24/qemu-ipod-classic). [VirtualBuddy](https://github.com/insidegui/VirtualBuddy) was a design reference for the library window. No code from these projects is included.

iPod is a trademark of Apple Inc. This project is not affiliated with Apple.

## License

[MIT](LICENSE). It covers this project's code only, not Apple's software.

---

<p align="center">
  <a href="https://www.buymeacoffee.com/oliverames"><img src="https://img.shields.io/badge/Buy_Me_a_Coffee-support-f5a542?style=for-the-badge&logo=buy-me-a-coffee&logoColor=white" alt="Buy Me a Coffee"></a>
</p>

<p align="center">
  <sub>
    Built by <a href="https://ames.consulting">Oliver Ames</a> in Vermont
    &bull; <a href="https://github.com/oliverames">GitHub</a>
    &bull; <a href="https://linkedin.com/in/oliverames">LinkedIn</a>
    &bull; <a href="https://bsky.app/profile/oliverames.bsky.social">Bluesky</a>
  </sub>
</p>
