# Worklog

Newest first. "Seen" means seen on the emulated screen or in the app.

## 2026-12-26

- The iPod has its own clear window with floating glass controls that hide when idle, and File > Take Screenshot saves a sharp picture of its screen. Seen in the app. Not yet checked: full screen, Reduce Transparency, Increase Contrast.
- Movies play on the 5.5G, with the iPod's own overlay on top. The iPod reads the file and hands over packets; the Mac decodes them. Copy-protected movies are left alone. With H.264, sound, pausing, seeking and picking up after a suspend work. With MPEG-4, only picture and sound have been checked.
- Slideshows play on the 5.5G. Slides change with a plain cut, without Apple's transitions.
- The iPod classic cannot run from Apple's download alone, because its software is encrypted with a key inside the chip.
- Photos appear. The iPod's parser stopped at the first photo because file name records did not state their padding. Seen on the 5.5G: the album list, thumbnails, full-screen photos and moving between them with the wheel.
- The app has a library of saved iPods, a setup assistant and an icon. Both models boot to the menus and play music. Suspend and resume work.

## Known gaps

- Unit tests have not run. GitHub Actions is refusing jobs over billing.
- Movies have not been checked on the 5G.
- Purchased games are listed but the firmware refuses to open them.
- Photos have not been checked on the 5G.
- About shows no model number.
- The emulated iPod does not sleep.
