# mina-ios

Goal: run the user's own Mac copy of Mina the Hollower on their own iPhone or iPad, by converting the Mac app rather than recompiling it (there is no source code).

The game runs on an iPhone Duo with iOS 27: picture, sound, controllers, touch controls and Steam Cloud saves. `docs/journey.md` tells how it got there, and `docs/plan.md` has what's left. Some notes in `docs/` are still predictions from reading source code, so trust what the device logs say over what the docs say.

## Read first

- `docs/game.md`: what the binary is made of
- `docs/known-gaps.md`: predicted failures in the order they should appear, with fixes
- `docs/plan.md`: milestones. Update its log as you go

Facts are marked **Seen** (reported by someone who ran or read it), **Predicted** (worked out from source, untested) or **Unknown**.

## Commands

```sh
scripts/check.sh            # Mac, Xcode, phone, game. Changes nothing
scripts/setup.sh            # converter/ and reference/ at pinned versions
scripts/inspect.sh          # writes reports/game.txt
scripts/run.sh [seconds]    # convert + install + launch, log in logs/
SKIP_CONVERT=1 scripts/run.sh 60    # relaunch the last build
CONVERT_ARGS="--no-metal-hud" scripts/run.sh    # pass options to convert_app.py
```

Settings live in `.env` (copy `env.example`).

## Layout

- `converter/`: our copy of macos-on-ios (MIT), created by `setup.sh`. Edit and commit it here. `converter/UPSTREAM.txt` records the version
- `converter/shim/overrides/<Library>.m` and `<Library>_*.m`: hand-written replacements for Mac-only libraries. A new file is picked up by name with no build changes
- `.claude/skills/`: how to do the recurring jobs, with their scripts: `test-on-iphone`, `diagnose-game`, `patch-game-code`, `share-check`, `port-mac-game`
- `reference/`: other projects, for reading only. Git-ignored
- Build output goes to `~/Library/Caches/mina-ios`, outside the project, because it contains game files

## Working loop

1. Make one change.
2. Run `scripts/run.sh`.
3. Read the log. `SHIM MISSING` and `SHIM STUB` name calls nobody has implemented. Most are harmless; look for one that lines up with the symptom.
4. A crash prints its stack. Diagnose from that before changing code.
5. Add what you learned to the log in `docs/plan.md`, and correct any doc that turned out wrong.

Call something fixed only after seeing it on the device.

## Rules

- The game install is read-only. Work on copies.
- Never commit or upload game files, converted apps, saves, provisioning profiles or certificates. `.gitignore` covers the usual ones; check `git status` before committing.
- Don't remove, fake or work around a Steam ownership or DRM check. If the Steam copy won't start without Steam, stop and tell the user. The GOG version is sold DRM-free and has a Mac build.
- Keep the game's own `libsteam_api.dylib`; with no Steam client on the phone it should just report that Steam is unavailable. Don't swap in one that claims success.
- Our own work may be shared: the scripts, docs, shims and the zip from `scripts/pack.sh`. Never share or commit game files or code, artwork, `Mina.ipa` or any converted app, saves, logs, passwords, tokens, keys, certificates, provisioning profiles, `.env`, or personal details such as names, device IDs and team IDs. The only exception is the patch list's short instruction snippets (110 bytes in 10 places). They only mark where a change goes. Keep the licenses and credits of reused code, check the exact contents before every upload, and publish only when the user asks for that upload. Still no App Store or TestFlight.
- Code reuse: `converter/` and `reference/hades2-ios` are MIT, so code can be adapted with credit. `reference/PortMaster-New/ports/mina` includes GPL parts, and `reference/mina-recomp` had no license file. Learn facts from those two, but don't copy their code.
- The reference projects are third-party code nobody here has audited. Read a script before running it.

## Ask the user

- To sign in to Xcode, trust the Mac on the phone, or turn on Developer Mode. Never ask for an Apple ID or Steam password.
- What they see and hear on the device. Logs won't show a stretched picture or missing music.
