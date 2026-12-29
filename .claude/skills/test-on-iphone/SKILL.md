---
name: test-on-iphone
description: Installs, launches and checks the converted game on the user's iPhone without risking their save. Covers backing up and restoring the save, scripts/run.sh and its test switches, scripted button presses, screenshots over the cable, and reading the log. Use it whenever something has to be built, installed, relaunched, measured or looked at on the phone, whenever a change needs proof, and when the user asks "does it work?", "try it", "take a pic of my screen", "what does the log say" or anything about fps, memory or heat, even if they don't mention testing.
---

# Test on the iPhone

Nothing in this project counts as fixed until it was seen on the phone. But the phone also holds the user's only save (outside `backups/` and Steam Cloud), and they may be playing. So: look first, back up, test, put things back.

`P=.claude/skills/test-on-iphone/scripts/phone.sh` below. Run it without arguments for its commands.

## Steps

1. **`$P status`.** If the game is running, the user may be playing, and installing or relaunching closes it. Ask before you go on. `light off` usually means that the phone is locked. Then backups still work, but nothing can be launched (`Locked` in the output of `run.sh`). Ask the user to unlock it.
2. **`$P backup before-<what>`** before every install, and before any run that goes past the title screen. If it says there's no save, stop. Don't install.
3. **Build and run:** `scripts/run.sh 40`. It converts, installs, launches, watches for 40 seconds and saves the log in `logs/`. `SKIP_CONVERT=1` relaunches the last build and is much faster when no code changed.
4. **Read the log:** `$P stats`, then the `SHIM` lines around the moment you care about. A crash prints its stack by itself. For a crash, a hang or missing input, use the `diagnose-game` skill.
5. **Look at it:** `$P shot <scratch folder>/x.png`, then open the picture. It refuses while the game isn't running, because it would show something private. It can't tell whether the user has switched to another app, so don't take one when they might have.
6. **Check the save:** `$P backup after-<what>`. If your test changed the save, tell the user and offer to put the old one back.
7. **Write it down** in the log in `docs/plan.md`: what changed, what was seen, what's next. Correct `docs/known-gaps.md` if it was wrong.

## Switches for `scripts/run.sh`

| Switch | What it does |
|---|---|
| `PAD_TEST="a@14,down@20"` | presses buttons at those seconds. Turns Steam Cloud off for that run |
| `PAD_TEST=live` | lets you press at any time with `$P press a down start` |
| `RESIZE_TEST=1` | shrinks and restores the game four times, like folding the phone. Give it 46 seconds |
| `RESIZE_TEST=2556x1179` | gives the game a window of that many pixels after 10 seconds, to see the picture on another device. It has to fit on the screen in use |
| `FPS_TEST=120` | stands in for the game's Max FPS setting, without changing it |
| `FILTER_TEST=CRT` | starts with that picture filter (`Off`, `CRT`, `HD`, `LCD`) and logs how long the graphics chip takes for each picture |
| `BACKGROUND_TEST=1` | keeps the app awake after it's left, so the log shows what still runs. Leave and return with `xcrun devicectl device process launch --device "$UDID"` and `com.apple.Preferences`, then the game's own ID |
| `SAVE=copy` | the game plays on a throwaway copy of the save, with Steam Cloud off. Use it for every test that goes past the title screen |
| `LAG_TEST=1` | lets `$P lag down.up.60` time button presses until the screen shows them. Use it with `SAVE=copy PAD_TEST=live`, in the pause menu, where nothing else moves |
| `CLOUD=off`, `CLOUD=skip` | no Steam Cloud, or only no check before the game. Use one of them unless Steam Cloud is what you test |
| `SAVES=restore`, `SAVES=restore:2`, `SAVES=off` | opens the list of older saves at the start; also restores its third row after six seconds; or makes no copies. With `SAVE=copy` the list has its own copies, in `tmp/save-history`, and never touches the real ones. Without it, `restore:2` replaces the real save |
| `ROWS=144` | the game's own picture height instead of one that fits the screen. Needs a new build |
| `HUD=1` | Apple's performance numbers on the screen |
| `CONVERT_ARGS="..."` | options for `converter/tools/convert_app.py` |

Reaching real gameplay loads the save, and the game then writes to it, so use `SAVE=copy` for that. `$P hold 2 right` walks. The copy is in `tmp/save-test` in the app's folder and is made anew at every such launch:

- To test at another spot, copy the two save files of a backup there within about a second of `SHIM save test` in the log. Later is too late, the game has read them.
- If the user plays during such a test, tell them that it won't count, and close the game afterwards so they don't go on by accident. If they want to keep it, copy `tmp/save-test` to `backups/` before anything relaunches, then follow "Putting a save back".

## Make "no result" mean something

- A log without button presses proves nothing if nobody pressed. End a manual test with something that is known to be logged, like a tap on the screen.
- The first seconds after a launch are loading. `stats` skips them for the frame rate, but memory takes longer to settle: give it a minute before you call it steady or growing.
- Measure before and after the change with the same steps, and change one thing at a time. Two bugs can cause one symptom, so a fix that changes nothing may still be right (gap 6).
- Screenshots are square, the screen isn't: its round corners can hide what a screenshot shows. The open Duo's have a radius of 165 pixels.
- A test on the open screen says nothing about the closed one. `status` shows which is in use.

## Measuring while the user plays

`$P stats` needs a run started by `scripts/run.sh`. For a game the user opened themselves, listen to its log over the cable. This closes nothing:

```sh
. scripts/lib.sh; load_env
idevicesyslog -u "$UDID" -p MinaTheHollower > <scratch folder>/x.txt & sleep 10; kill $!
grep 'SHIM STATS' <scratch folder>/x.txt
```

Keep `-u` (other phones may be known to this Mac) and `-p` (the rest of the log is private). Keep it short: while it listens, the game looks for input about 70 times a second instead of 2000, so only `fps` and `mem` are right after the first line.

## Putting a save back

This overwrites the save on the phone, so ask the user first, naming the backup. Close the game, back up what's there now, copy the files, then read them back and compare:

```sh
. scripts/lib.sh; load_env; G="Library/Application Support/Yacht Club Games/Mina the Hollower"
for f in saveData.yc saveData.bak.yc; do
  xcrun devicectl device copy to --device "$UDID" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
    --source "backups/<folder>/$f" --destination "$G/$f"
done
```

With Steam Cloud on, the sync sees this as a change on the phone and uploads it at the next start. Say so when you ask.

## What only the user can tell you

Sound, how the controls feel, thumbs on the touch buttons, real accounts, and whether a picture looks wrong. Tell them exactly what to try and what to report, in one short list. Never ask for a password, and don't ask how it compares with a Mac or PC: they have only played it on the iPhone.
