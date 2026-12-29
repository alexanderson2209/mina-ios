# Mina the Hollower on iPhone and iPad

This turns your own Steam copy of Mina the Hollower into an app for your iPhone or iPad. The Mac version's own program runs on the device, at up to 120 fps. There's no emulation, no streaming and no jailbreak.

**[See the project's page](https://alexanderson2209.github.io/mina-ios/)**, where you can try the picture filters in your browser.

**Unofficial.** Not made or supported by Yacht Club Games, Valve or Apple. There are no game files here: you need to own the game on Steam, and you make the app yourself.

**Something doesn't work?** Please [report it here](https://github.com/alexanderson2209/mina-ios/issues), not to Yacht Club Games. They didn't make this port and can't help with it.

![The game on an open iPhone Duo: Mina in the Blighted Docks](docs/images/game.jpg)

## Install it

You need the game on Steam, an iPhone or iPad with iOS 17 or later, an Apple ID and a computer.

| Your computer | What happens | Tried |
|---|---|---|
| [Windows](docs/install.md#windows) | A script makes `Mina.ipa`. You install it with a signing tool | Making it: yes, on Windows 11. Installing from Windows: not yet |
| [Mac](docs/install.md#mac) | With Xcode, the script also signs and installs it. Without, as on Windows | Yes |
| [Linux](docs/install.md#linux) | As on Windows | **Not yet.** It should work |

In short: download `mina-ipa.zip` from the [latest release](https://github.com/alexanderson2209/mina-ios/releases/latest), unpack it and run `make_ipa.py`. If you don't have the Mac version of the game, the script downloads it from Steam with your account.

**[The full guide](docs/install.md)** goes through every step, including signing, updates and what to do when something fails.

> So far, only one device has been tried: an iPhone Duo with iOS 27.3. The game needs about 1.5 GB of memory, so older devices may not manage it.

## What's good, and what isn't

| Good | Not so good |
|---|---|
| Full speed: 60 or 120 fps | With a free Apple ID, you install it again every 7 days |
| Fills squarer screens instead of showing black bars | Long iPhones keep bars at the left and right |
| Steam Cloud: one save for phone and computer | No other Steam features, such as achievements |
| Touch buttons, or a controller with the right prompts | No rumble, and only one controller model tried |
| Pauses when you leave it | Made for one version of the game, so updates have to wait for this project |
| Optional CRT, HD and LCD filters | Not every boss room, map and conversation has been checked |

**[What this port changes](docs/port.md)** has the whole list, how Steam Cloud saves work, and the measurements.

### The world fills the screen

![Before: black above the world and behind the status bar. Now: the world fills the screen](docs/images/status-bar.jpg)

### Touch buttons

They disappear as soon as a controller is connected.

![The touch buttons on the game's first scene](docs/images/touch-controls.jpg)

### Picture filters

Switch them in the game: **Options > Video > Filter**. ([Close-up](docs/port.md#everything-that-changed))

![The same scene with the filter off, and with the CRT, HD and LCD filters](docs/images/filters.jpg)

## Questions

**Is this piracy?** No. It only works with a copy that you own, and doesn't touch any ownership check or copy protection. The finished app contains your copy of the game, so please don't share it.

**Is it allowed?** We can't promise that. [Steam's agreement](https://store.steampowered.com/subscriber_agreement/) says that you may not change or reverse engineer a game, except where the law allows it, and this port changes 28 instructions in your copy. Mods do much the same. We know of no rule by Yacht Club Games about ports or mods. It's your account, so it's your decision.

**Can I just download the finished app?** No, for the same reason.

**Does it work with the GOG version?** Not at the moment. The script only accepts the Steam version it was made for.

**Does it see my Steam password?** If you sign in to Steam Cloud with it, the app sends it encrypted to Steam and doesn't save it. You can also scan a code, or not sign in at all. [More on this](docs/port.md#steam-cloud-saves)

**Will it work with other Mac games?** Perhaps with some changes. The converter isn't tied to this game; [the story of this port](docs/journey.md#trying-this-with-another-game) has advice.

## For developers

| | |
|---|---|
| [docs/build.md](docs/build.md) | Build it from source, test it, change it, and how to help |
| [docs/journey.md](docs/journey.md) | How the port was made, wrong turns included |
| [docs/approach.md](docs/approach.md) | How the conversion works, and the alternatives |
| [docs/known-gaps.md](docs/known-gaps.md) | Every problem we met or expected, and its fix |
| [docs/game.md](docs/game.md) | What the Mac version is made of |
| [docs/plan.md](docs/plan.md) | What's left, and the log |
| [docs/sources.md](docs/sources.md) | Links, versions and licenses |
| [converter/](converter) | The converter, our copy of macos-on-ios |

## Credits and license

- The converter is [macos-on-ios](https://github.com/zorrobyte/macos-on-ios-public) by Ross Fisher.
- Parts of the sound and Steam Cloud code are adapted from [hades2-ios](https://github.com/Neeeser/hades2-ios) by pythontyphon.
- The upload checks follow the ones in [Tolkara](https://github.com/tolkara/tolkara).
- [PortMaster](https://github.com/PortsMaster/PortMaster-New/tree/main/ports/mina) found the game's memory leak.
- Two sets of mods gave us ideas, with code of our own:
  - [Any Aspect Ratio](https://github.com/TLin-Y/SteamAnyAspectRatioMods) by TLin-Y: the world behind the status bar, and centered small rooms.
  - The [CRT](https://www.nexusmods.com/minathehollower/mods/1), [HD](https://www.nexusmods.com/minathehollower/mods/2) and [LCD](https://www.nexusmods.com/minathehollower/mods/4) mods by BonusJZ: the three filters.
- The HD filter also uses ideas from Hyllian's xBR.

The code is under the [MIT license](LICENSE), and so are [macos-on-ios](converter/LICENSE) and [hades2-ios](converter/LICENSE-hades2-ios.txt). That doesn't cover the game, or the screenshots in `docs/images` and `docs/web`: they show Mina the Hollower, which belongs to Yacht Club Games. If you hold rights to something here and want it changed or removed, please [open an issue](https://github.com/alexanderson2209/mina-ios/issues). All names and trademarks belong to their owners.
