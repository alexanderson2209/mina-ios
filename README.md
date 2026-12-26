# mina-ios

Getting the Mac version of Mina the Hollower to run on an iPhone or iPad you own, from a copy of the game you own.

**Status: nothing has been built yet.** The research is done; nothing here has been tried against the game or a phone.

## You need

- An Apple silicon Mac with the full Xcode app and [Homebrew](https://brew.sh)
- An iPhone or iPad with Developer Mode on, connected by USB for the first run
- An Apple ID signed in to Xcode. The converter expects a paid developer account; a free one is untested and its apps expire after 7 days
- Mina the Hollower installed on the Mac, from Steam or GOG
- A game controller. Touch only works as a mouse at first

## Start

1. Move this folder somewhere outside iCloud Drive, for example `~/Developer/mina-ios`.
2. Open it in Claude Code.
3. Send this as your first message:

> Read CLAUDE.md and everything in docs/. Run scripts/check.sh and help me fix whatever it reports. Then run scripts/setup.sh and scripts/inspect.sh, compare the report with docs/known-gaps.md, and tell me what you'd change before we convert anything.

## What's here

| | |
|---|---|
| `CLAUDE.md` | Instructions Claude Code reads automatically |
| `docs/game.md` | What the Mac game is made of |
| `docs/approach.md` | How the conversion works, and the alternatives |
| `docs/known-gaps.md` | What will probably break, and the likely fix for each |
| `docs/plan.md` | Milestones and a progress log |
| `docs/sources.md` | Every link, pinned version and license |
| `scripts/check.sh` | Checks the Mac, phone and game. Changes nothing |
| `scripts/setup.sh` | Downloads the converter and the reference code |
| `scripts/inspect.sh` | Reports what your copy of the game contains |
| `scripts/run.sh` | Converts, installs and launches, then saves the log |

Keep the converted app on your own devices. Sharing it would be sharing the game.
