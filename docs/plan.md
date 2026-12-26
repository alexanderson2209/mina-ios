# Plan

## Milestones

- [x] **0. Baseline.** `check.sh` passes. The game opens on the Mac with Steam fully quit. `inspect.sh` report matches `game.md`, or `game.md` is corrected.
- [ ] **1. Toolchain.** The converter's own test app runs on the phone (`converter/probe`, quick start in `converter/README.md`). This separates signing problems from game problems.
- [ ] **2. It launches.** Mina converts, installs and starts, even if it crashes. Record the first error.
- [ ] **3. Picture.** Title screen, right way up and filling the screen. Gaps 2, 3 and 4.
- [ ] **4. Sound.** Gap 1. If audio crashes the app at startup, do this before milestone 3.
- [ ] **5. Playable.** A keyboard works, then a controller, and a save survives a restart. Gap 5 needs new code.
- [ ] **6. Stable.** One hour of play with steady memory, and it survives switching apps. Gaps 6 and 8.
- [ ] **7. Comfortable.** On-screen controls, Mac saves copied over, HUD off. Gap 7.

Worth doing before the first launch, because they're near-certain and quick: both crashes in gap 0, the CoreAudio and AudioToolbox shims, the landscape setting and the screen scale (including `convertSizeToBacking:`). Then a failure is more likely to be something new.

## Open questions

- Exactly which SDL2 version is inside? 2.30 or later. `setup.sh` fetches 2.32.10 as a stand-in
- Which way will the phone be used, folded or open? It reports as an iPhone Duo

Answered: the Steam copy runs with Steam quit, paid developer account (profiles last a year), iPhone19,4 on iOS 27.3.1, and the memory leak code is still there.

## Log

Newest first: date, what changed, what happened on the device, what's next.

- 2026-12-25: `check.sh` passes, `setup.sh` and `inspect.sh` run, nothing converted. `~/Applications/Mina the Hollower.app` is only a Steam shortcut, so `find_game` now skips it; the game is on the SD card. Read the game's code: two new startup crashes (gap 0) and no controller support (gap 5). Next: test on the Mac with Steam quit, then the shim changes.
- 2026-12-25: Project created from research. Nothing run.
