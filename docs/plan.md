# Plan

Open work is in the [issues](https://github.com/oliverames/ipod-ios-research/issues). The next three steps:

1. Work through the [testing list](https://github.com/oliverames/ipod-ios-research/issues/2), starting with movies and photos on the 5G.
2. Clear up the wording and the wait of the first cover search ([#8](https://github.com/oliverames/ipod-ios-research/issues/8)).
3. Purchased games: find one that its owner bought, then test the route through iTunes ([#4](https://github.com/oliverames/ipod-ios-research/issues/4)).

Later: an iPhone app. The core has no Mac dependencies, but speed, distribution and touch control are untested.

## Decided

- MIT licence, public repository, and a ready-made Mac download.
- Firmware comes only from Apple and is never patched. No copy protection is removed or worked around.
- The window shows the whole iPod, with an option to hide the wheel.
- No more interface pictures for now.

## Dead ends

- iPod classic: its software is encrypted with a key inside the chip ([#6](https://github.com/oliverames/ipod-ios-research/issues/6)).
- The known archive of store games depends on other buyers' accounts ([#4](https://github.com/oliverames/ipod-ios-research/issues/4)).
- Apple's iTunesLibrary framework says that songs have covers but hands over almost none, so the Music app is asked instead.
- Lowering the battery voltage of a running iPod shows few levels, because the firmware averages it slowly. Start the iPod at each voltage.
