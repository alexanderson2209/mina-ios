# Build and change it yourself

For developers: how to build everything from source, test it, and make the zip that others use. If you only want to play, follow [install.md](install.md).

Building needs a Mac, because our libraries are compiled with Xcode. On Windows and Linux you can work on `ipa/make_ipa.py` and run its tests.

## What you need

- An Apple silicon Mac with Xcode and [Homebrew](https://brew.sh), and about 5 GB of free space
- `xcodegen`: `brew install xcodegen`
- An iPhone or iPad with Developer Mode on, connected by cable
- An Apple ID signed in to Xcode. We've only used a paid developer account
- Mina the Hollower installed from Steam on this Mac, build 24161969. The patches are made for that build

## First build

```sh
git clone https://github.com/alexanderson2209/mina-ios.git
cd mina-ios
cp env.example .env
scripts/check.sh
```

Keep the folder out of iCloud Drive. `check.sh` changes nothing. It lists what's missing and shows the values for `.env`: your device, your certificates and the game. If Steam keeps the game on another disk, set `GAME_APP`.

When it says **Ready**:

```sh
scripts/run.sh 60
```

This converts a copy of the game, signs it, installs it, starts it and watches it for 60 seconds. The log goes to `logs/`. The converted app stays in `~/Library/Caches/mina-ios`, outside the project, because it contains the game.

Installing again over the same app keeps the save. Deleting the app deletes it.

## Change something

1. Change one thing.
2. Run `scripts/run.sh`, or `SKIP_CONVERT=1 scripts/run.sh` to start the last build again.
3. Read the log. `SHIM MISSING` and `SHIM STUB` name system calls that nobody has written yet. Most are harmless.
4. A crash prints its stack by itself.

| Where | What |
|---|---|
| `converter/shim/overrides/<Library>.m`, `<Library>_*.m` | Our replacements for Mac libraries. A new file is picked up by its name |
| `scripts/lib.sh`, `scripts/run.sh` | The eleven patches to the game's program, each explained |
| `converter/tools/convert_app.py` | The converter. `--help` lists its options, and `CONVERT_ARGS` passes them on |
| `ipa/make_ipa.py` | The script for players, in plain Python |
| `scripts/steam-cloud.json` | Which saves are synced, and copied for "Restore a Save" |

The top of `scripts/run.sh` lists its test switches. Three that help a lot:

- `SAVE=copy` lets the game use a throwaway copy of the save.
- `PAD_TEST="a@14,down@20"` presses controller buttons at those seconds.
- `HUD=1` shows Apple's performance numbers.

`scripts/setup.sh` downloads other projects into `reference/`, for reading only. You don't need them to build. Check their licenses before you reuse anything: two of them don't allow it ([sources.md](sources.md)).

## Tests

None of these need the game or a device:

```sh
python3 ipa/test_make_ipa.py              # the script for players. Also on Windows and Linux
python3 converter/tools/test_macho.py     # changes to program files
converter/tools/test_steam_cloud.sh       # Steam Cloud rules, against a made-up Steam
converter/tools/test_save_history.sh      # which older saves are kept, and going back to one
converter/tools/test_filters.sh           # the picture filters
```

Nothing counts as fixed until it was seen on a device.

## Make the zip for players

```sh
scripts/pack.sh
```

It writes `mina-ipa.zip` to `~/Library/Caches/mina-ios`. Run `scripts/run.sh` once before, because it gets the signing profile. `pack.sh` makes an app with the new zip and compares it with the converter's app, file by file. If they differ, there is no zip.

The zip has our script, our compiled libraries, the list of changes, and the names and checksums of the game's files. It has no part of the game. Before you upload it, run the check described in `.claude/skills/share-check/SKILL.md`.

## After an update of the game

The patches name a function and the exact instructions they expect there. If an update changes them, the build stops instead of guessing.

1. Run `scripts/inspect.sh` and compare the report with [game.md](game.md).
2. Fix the patches that no longer fit. `picture_rows` in `scripts/lib.sh` also has fixed addresses that will move with every build.
3. Play it on a device: picture, menus, saves, controller, memory.
4. Run `scripts/pack.sh`. It takes the new version's number and checksums from your copy.

## Working with an AI agent

Most of this project was written with Claude Code. `CLAUDE.md` has the rules it follows, and `.claude/skills/` describes the recurring jobs. A good first message:

> Read CLAUDE.md and docs/. Run scripts/check.sh and help me fix whatever it reports. Then tell me what you'd do next, before you change anything.

[journey.md](journey.md) tells how the port was made, wrong turns included.

## Reports and changes from others

These help the most, because we can't test them here:

- another iPhone or iPad: does it start, how does the picture look, does it stay open?
- the script on Linux
- iloader and Sideloadly
- PlayStation and Switch Pro controllers

Never attach `Mina.ipa`, a converted app, files or code of the game, or saves. Look through a log before you post it. Changes that work around ownership checks or copy protection won't be accepted.
