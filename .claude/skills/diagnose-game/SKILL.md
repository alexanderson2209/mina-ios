---
name: diagnose-game
description: Finds out why the converted game crashes, hangs, shows a black or wrong picture, ignores input, has no sound, slows down or eats memory, and decides where the fix belongs (a shim, the converter or a patch to the game). Also the guide for writing or changing a shim, the replacement for a Mac-only library. Use it for any misbehaviour on the iPhone or in the simulator, for SHIM MISSING, SHIM STUB, SHIM Metal FAILED or "press dropped" in a log, for a crash report, and before editing anything in converter/shim.
---

# Diagnose the game

The game is a Mac program that believes it's on a Mac. Most faults are a system call that answers differently from a Mac, or at a different moment. Find the exact place where things stop before you change code. In this project, one trace found in a single run what three theories had missed.

## Start here

1. Look the symptom up in `docs/known-gaps.md`. It lists every known problem, its cause and its fix, and what was tried in vain.
2. Get a log of it happening, using the `test-on-iphone` skill. If you can't make it happen on demand, work on that first.
3. Pick the tool by symptom:

| Symptom | First look |
|---|---|
| Crash | `scripts/run.sh` prints the stack. Later: `python3 converter/tools/crash.py MinaTheHollower "$UDID"` |
| Closed without a stack | end of the log: `terminated due to`. Compare `mem` and `avail` for memory; also heat, or drawing in the background |
| Hang, 0 fps, almost no CPU | stacks of all threads, see below. Find who waits for whom |
| Black or wrong picture | `SHIM Metal ... FAILED`, then a screenshot. Rejected shaders are in the app's `Documents/shimdump/` |
| No input | follow the press: `held` in `SHIM STATS` (iOS has it), `press dropped` (UIKit took it), `delivered` in `SHIM polls` (the game took it) |
| No sound | `SHIM CoreAudio: no answer for property`. If the game can't open audio it goes on silently |
| Memory grows | idle, during play, and after `RESIZE_TEST=1`. Three different causes so far |
| Something Mac-only missing | `SHIM MISSING` and `SHIM STUB` name calls nobody implemented. Most are harmless; look for one that fits the symptom and the moment |

## Tools

- **Stacks of all threads in a hang.** The debugger crashed when attached to this phone. This works instead: make the game abort, and iOS writes a report. It ends the game, so check first that the user isn't playing.
  ```sh
  . scripts/lib.sh; load_env
  xcrun devicectl device process signal --device "$UDID" --pid <pid from phone.sh status> --signal SIGABRT; sleep 3
  python3 converter/tools/crash.py MinaTheHollower "$UDID" --all
  ```
- **Tracing.** `CONVERT_ARGS="--trace CLASS.SELECTOR" scripts/run.sh` logs calls to an Objective-C method (no result, at most 4 arguments). Trace several points along the way and see which is the last to fire.
- **The game's code.** The `patch-game-code` skill shows what the game does with an answer.
- **SDL2's source.** SDL2 is built into the game, so `reference/SDL2/src` is where most questions to the system come from. The version is 2.30 or later, not exactly known, so check the game's own code when it matters.
- **The simulator** needs no install of 837 MB and no phone. It can't run the game itself, but a small app that makes the same calls showed several startup crashes within minutes. `converter/tools/test_cloud_screens.sh` is an example of such an app.

## Where the fix belongs

Prefer the first that works:

1. **A shim** (`converter/shim/overrides/`): the system answers wrongly or not at all. This survives game updates and may help other games.
2. **The converter** (`converter/tools/convert_app.py`): the app is put together wrongly. Behaviour for one game goes behind an option.
3. **A patch to the game** (`patch-game-code` skill): only for a bug or a fixed number inside the game. It ties us to one version of it.

Fix the cause at the right level. Mapping the controller to keys worked, but showed keyboard prompts. Pretending to be a controller where SDL2 looks for one fixed the presses, the prompts and the touch buttons together.

An ownership or DRM check is never a fault to fix. Stop and tell the user.

## Writing a shim

- `<Library>.m` or `<Library>_<Topic>.m` in `converter/shim/overrides/`; new files are picked up by name. Put a comment at the top that says what it does and why.
- Answer like a real Mac would, including objects where the caller releases or stores them. NULL where a Mac never returns NULL caused three startup crashes. Log questions you can't answer.
- **Moments matter more than answers.** The game runs its own loop, so our library starts UIKit on a second stack. Before UIKit is up, don't touch GameController or wait for the main queue. Never wait on the main thread for work that is queued on the main thread.
- The game has threads of its own (`ycGameThread`, `ycRenderer`) next to the main one. Stopping the main thread doesn't stop the game.
- The game thread never drains its autorelease pool. A wrapper around a `new...` method needs `NS_RETURNS_RETAINED`, or everything it returns stays in memory.
- Hooks on file checks run inside system locks. Ask for anything like `NSBundle.mainBundle` before installing them.
- The game quits with `_Exit`, so `atexit` doesn't run. `ShimBeforeExit` does.
- Put test-only behaviour behind an environment variable, as `SHIM_PAD_TEST` does, and pass it on in `converter/tools/run_app.sh`.

## Before you call it done

1. Run the tests that touch what you changed. Independent ones can run at the same time:
   - `cd converter/tools && python3 -m unittest test_macho` for the converter
   - `converter/tools/test_steam_cloud.sh` for the Steam Cloud rules
   - `converter/tools/test_save_history.sh` for the copies of older saves
   - `converter/tools/test_filters.sh` for the picture filters
   - `cd ipa && python3 test_make_ipa.py` for the script for other people
2. See it on the phone, and measure that fps and memory are as before.
3. Update the gap in `docs/known-gaps.md` (Seen, Predicted or Unknown), and say what was tried and didn't help.
4. If shims, converter options or patches changed, `scripts/pack.sh` has to run again, so that the download for others has them too.
