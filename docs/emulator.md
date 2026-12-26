# The emulator

## Hardware

PortalPlayer PP5021C/5022 with two ARM7TDMI cores, interrupts, timers, mailboxes, DMA, GPIO, I2C, the power manager, an ATA disk, the click wheel, audio output, and the Broadcom BCM2722 display chip.

## Simplifications

The firmware is never patched. These parts are not faithful to the hardware:

- There is no boot ROM. The operating system is loaded the way the boot loader would leave it, so Apple's boot logo never appears.
- The serial number and device information are made up for each iPod.
- The display chip runs none of its own programs. It answers the messages the firmware sends to it. Slideshow transitions are plain cuts, and movies are decoded by the Mac.
- Clocks are always locked, and I2C and display transfers finish at once.
- Each core runs at 40 million instructions a second, and as fast as possible during startup.

## Firmware

Downloaded only from Apple, over HTTP because Apple's server does not offer these files over HTTPS, and checked against these hashes.

| File | Bytes | SHA-256 |
| --- | --- | --- |
| [iPod_25.1.3.ipsw](http://appldnld.apple.com/iPod/SBML/osx/bundles/061-2967.20080313.Cnvkg/iPod_25.1.3.ipsw) (5.5G) | 6,533,633 | `840b2480ad5b692c098cb772c3d2bf8f58bf37557788782b596ac01c27ecdc32` |
| [iPod_13.1.3.ipsw](http://appldnld.apple.com/iPod/SBML/osx/bundles/061-2965.20080313.R45jT/iPod_13.1.3.ipsw) (5G) | 6,526,351 | `66aad071f960061dcfbdfe69773a698a59b9635c18ba9cb4478f57fd69306cb7` |
