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

The archive in Google Drive (`My Drive/Clickwheel Games`) holds the game files and the unique `IC-Info.sidb` keybag file. The games install through the iPod Simulator like any other games folder; the keybag file must also go on the iPod disk.

Steps:

1. Extract the game folders:
   `./scripts/extract-games.sh "/Users/oliverames/Library/CloudStorage/GoogleDrive-oliverames@gmail.com/My Drive/Clickwheel Games" [target_dir]`
   That expands `iPod.Games.Files.7z` into `target_dir/iPod Games Files/All iPods/iPod_Control/Games_RO` (47 games for all iPods) and `target_dir/iPod Games Files/iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO` (7 video-only games), 54 in total. `iTunes.Games.Files.7z` holds the `.ipg` packages and is not needed for the emulator.
2. Open the simulator app and create an iPod (New iPod, Apple software, name and storage).
3. In the "Music and games" step, add the two extracted `Games_RO` folders as games folders. Both must be part of the same sync: a sync that names only some games folders removes any game on the iPod that is not in them.
4. Sync. The games are copied onto the iPod; games with a `.sinf` license are listed as "Needs iTunes authorization".
5. Copy the keybag file onto the iPod disk image:
   `./scripts/copy-ic-info.sh "/Users/oliverames/Library/CloudStorage/GoogleDrive-oliverames@gmail.com/My Drive/Clickwheel Games" <disk image>`
   The script uses the built `ipodfiles` binary to write `IC-Info.sidb` into `iPod_Control/iTunes/` on the disk image. Build the package first (`scripts/build-app.sh`).

Note: `IC-Info.sidb` is unique to the iPod it was written for. To authorize the games it must match that iPod's identity (FireWire GUID and serial). The emulator's iPod serial and GUID are set per iPod; to use the archived file, the iPod record must carry the GUID the file is bound to. The archive's file was written for an iPod whose identity matches the emulator's default identity (serial `SIM0000PV9K`, GUID `0x000A_2700_0000_0001`); if the games still refuse to launch, the iPod record must be given that same GUID.
