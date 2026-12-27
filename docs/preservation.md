# Preservation checklist

Planning checklist from October 2026. No physical-device actions have been performed. Preserve the source device and data before experimentation.

## Before emulation work

- [ ] Record model number, capacity, visible firmware version, and relevant condition. Do not publish serial numbers or account identifiers.
- [ ] Determine whether games are installed/purchased on the iPod, in a computer library or backup, or represented as separate files. Keep those cases distinct.
- [ ] Make a verified backup using a trusted, documented workflow. Keep an untouched original and a separate working copy; record checksums where appropriate.
- [ ] Confirm the backup is readable and represents music, metadata, and game data important to the owner. Do not assume a successful sync is a full preservation backup.
- [ ] Keep firmware, disk images, game files, account data, and credentials out of this repository and public issues, logs, or screenshots.
- [ ] Verify applicable ownership, licensing, and service terms before extracting, transferring, or executing copyrighted or DRM-protected content.

## Game compatibility caveat

The [iPod emulator known-bugs list](https://github.com/siggifly/ipod-emulator/blob/dev/KNOWN-BUGS.md#purchased-titles-do-not-launch) reports purchased titles fail even with matching identity. The [game recompilation project](https://github.com/Olsro/iPodClickWheelRecomps) is not a substitute for the original game library. A full library is valuable source material but does not establish that titles can run in an emulator.

## Not done

No firmware or game files were downloaded, extracted, uploaded, or committed. No firmware dump/decryption steps or device modifications were performed.
## Installing the preserved clickwheel games in the iPod Simulator

The game files and the unique `IC-Info.sidb` keybag are **not** part of this repository. Download them from the [Clickwheel Games Preservation Project](https://github.com/Olsro/ipodclickwheelgamespreservationproject) (or use the copy already in Google Drive → `My Drive/Clickwheel Games`). That project also documents how the keybag works and which iPod identity it belongs to.

### 1. Get the game folders

Extract `iPod.Games.Files.7z` (the archive that holds the ready-to-use folders):

- `iPod Games Files/All iPods/iPod_Control/Games_RO` — 47 games for all iPods
- `iPod Games Files/iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO` — 7 video-only games

Total: 54 games. `iTunes.Games.Files.7z` holds the `.ipg` packages and is not needed for the emulator. If your archive lives in Drive, the helper script does the extraction for you:

```sh
./scripts/extract-games.sh "/Users/oliverames/Library/CloudStorage/GoogleDrive-oliverames@gmail.com/My Drive/Clickwheel Games" ~/ClickwheelGames
```

### 2. Install into an iPod in the Simulator app

1. Create an iPod in the app (New iPod → Apple software → name and storage).
2. In the **Music and games** step, drag the two extracted `Games_RO` folders onto the Games drop target (or use **Add Folder…**). Both folders must be part of the same sync: a sync that names only some game folders removes any game already on the iPod.
3. **Sync**. The games are copied to `iPod_Control/games_RO`. Games with a `.sinf` licence show as "Needs iTunes authorization" until the keybag is present.
4. **Keybag**: In **Settings → Games**, use **Add Keybag Folder…** and pick the folder that contains `IC-Info.sidb` (the archive root works). `Store.installPreservedKeybag(_:archiveDir:)` writes `IC-Info.sidb` to `iPod_Control/iTunes/` on the iPod's disk. Without the app, the same file can be written with:

```sh
./scripts/copy-ic-info.sh <archive_dir> <disk image>
```

### 3. Identity note

`IC-Info.sidb` is unique to the iPod it was written for: the firmware builds the game keybag from `iEKInfo` + `IC-Info.sidb` + the device GUID/serial. The preservation archive was produced on an iPod whose identity matches a fresh simulator iPod (serial `SIM0000PV9K`, GUID `0x000A_2700_0000_0001`). If you are using an archive made for a different iPod, set that iPod record's `identity.serial` and `identity.guid` to match before copying the keybag. If games still refuse to launch, re-check the GUID first.

### 4. Reproducibility for others

- The repository contains **no** game data, no firmware and no keybag — only the two small helper scripts and the app support above.
- **One-click setup**: The iPod Simulator app now includes a "Games Setup" step that lets you either:
  - **Download All Games**: Automatically downloads the latest Clickwheel Games Preservation Project ZIP from GitHub, extracts it, creates a fresh 5.5G disk image, copies the two `Games_RO` folders and `IC-Info.sidb` to the appropriate locations, and sets up the keybag.
  - **Manual Setup**: Opens a file picker so you can select an existing archive folder containing the games and keybag (useful if you already have the files from Google Drive).
- Always download the games from the upstream Clickwheel Games Preservation Project so the source stays traceable.
- `scripts/build-app.sh` builds the app; `scripts/copy-ic-info.sh` and `scripts/extract-games.sh` are the only maintenance scripts.
