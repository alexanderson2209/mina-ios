# mina-ios

Getting the Mac version of Mina the Hollower to run on an iPhone or iPad you own, from a copy of the game you own.

**Status:** the game runs on an iPhone Duo with iOS 27: picture, sound, controllers, touch controls and Steam Cloud saves. No other device has been tried. `docs/plan.md` has what's left.

![The game on an open iPhone Duo: Mina in the Blighted Docks](docs/images/game.jpg)

Without a Mac or this project: `scripts/pack.sh` makes a small zip with a script that turns someone's own copy of the game into an app they sign and install themselves. See `ipa/README.txt`. It works on Windows 11 and on a Mac; Linux hasn't been tried yet.

## Made for the phone's screen

The game draws as many rows as the open screen has room for, and the status bar lies on top of the world.

![Before: black above the world and behind the status bar. Now: the world fills the screen](docs/images/status-bar.jpg)

Without a controller, touch buttons appear. They disappear as soon as one is connected.

![The touch buttons on the game's first scene](docs/images/touch-controls.jpg)

## Picture filters

Three optional looks, switched in the game under Options > Video > Filter with left, right or A. Off shows the game's picture as it is.

![The Filter line in the game's video options, with CRT on](docs/images/filter-menu.jpg)

![The same scene with the filter off, and with the CRT, HD and LCD filters](docs/images/filters.jpg)

- **CRT**: glowing lines with fine color stripes and a soft glow, like an old TV
- **HD**: smooths round and slanted shapes and keeps most straight edges
- **LCD**: a fine pixel grid, like an old handheld

Up close, at the phone's real pixel size:

![Close-up of the four versions](docs/images/filters-closeup.jpg)

The game keeps its 120 fps with each of them. (The last two pictures were made on a Mac, by running the same filters over a screenshot from the iPhone.)

## You need

- An Apple silicon Mac with the full Xcode app and [Homebrew](https://brew.sh)
- An iPhone or iPad with Developer Mode on, connected by USB for the first run
- An Apple ID signed in to Xcode. The converter expects a paid developer account; a free one is untested and its apps expire after 7 days
- Mina the Hollower installed on the Mac, from Steam or GOG
- A game controller, if you don't want to use the touch controls

## Start

1. Move this folder somewhere outside iCloud Drive, for example `~/Developer/mina-ios`.
2. Open it in Claude Code.
3. Send this as your first message:

> Read CLAUDE.md and everything in docs/. Run scripts/check.sh and help me fix whatever it reports. Then run scripts/setup.sh and scripts/inspect.sh, compare the report with docs/known-gaps.md, and tell me what you'd change before we convert anything.

## What's here

| | |
|---|---|
| `CLAUDE.md` | Instructions Claude Code reads automatically |
| `docs/journey.md` | How this app was made, wrong turns included. Start here to understand the project |
| `docs/game.md` | What the Mac game is made of |
| `docs/approach.md` | How the conversion works, and the alternatives |
| `docs/known-gaps.md` | What will probably break, and the likely fix for each |
| `docs/plan.md` | Milestones and a progress log |
| `docs/sources.md` | Every link, pinned version and license |
| `scripts/check.sh` | Checks the Mac, phone and game. Changes nothing |
| `scripts/setup.sh` | Downloads the converter and the reference code |
| `scripts/inspect.sh` | Reports what your copy of the game contains |
| `scripts/run.sh` | Converts, installs and launches, then saves the log |
| `scripts/pack.sh` | Makes the zip for people without this project, and checks it |
| `ipa/` | That script, its guide and its tests |

Keep the converted app on your own devices. Sharing it would be sharing the game.
