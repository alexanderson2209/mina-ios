---
name: port-mac-game
description: Checks whether another Mac game (or app) the user owns can run on an iPhone or iPad with this project's converter, and leads through porting it step by step. Use it when the user mentions a different game or app for the phone, asks "would this work with X?", "can we do the same for X?", wants to start a new port, or wants to know what of this project can be reused.
---

# Port another Mac game

This comes from one finished port, Mina the Hollower, and one the converter's author did, Cyberpunk 2077. Treat it as a good order to work in, not as a proven recipe. `docs/journey.md` has the long story.

## 1. Can it work? (minutes, changes nothing)

Point `X` at the program in the game's `Contents/MacOS`. The game folder is read-only for us.

| Question | Check | Stop if |
|---|---|---|
| Is the code arm64? | `lipo -archs "$X"` | only x86_64 |
| Does it draw with Metal? | `otool -L "$X"` | only OpenGL, or it needs a translation layer you can't replace |
| Does it generate code while running (JIT)? | libraries like Mono, V8, LuaJIT; `codesign -d --entitlements - "$X"` for `allow-jit` | the game can't run without it |
| Does it start without its store client? | the user starts it with the client closed | it refuses. Don't work around an ownership or DRM check; a DRM-free copy may exist |
| Is it encrypted or protected against changes? | `otool -l "$X"` for `cryptid 1`; anti-cheat libraries | yes |
| Will it fit? | size on disk, memory in use on the Mac | far beyond what the device allows. Mina gets about 3.3 GB on an iPhone Duo |

Then find out how hard it will be:

- **Which system calls are missing on iOS?** `python3 converter/tools/gap.py "$X"`. A long list is normal; many calls are never made.
- **Which engine and libraries, and are they separate files?** A separate SDL2, FMOD or similar may be swapped for its iOS version. One that's built in, as in Mina, has to be answered through shims.
- **Are the function names still there?** `nm "$X" | wc -l`. Without them, patching is far harder.
- **Has someone ported it before?** Look for ports to Android, Linux handhelds and consoles. They document the failures you'll meet. Check the license before using code; facts are free to use.

Tell the user the verdict, the biggest risk and what's unknown before you build anything.

## 2. Set up

- Follow the README in `converter/` and the layout it uses for games: `converter/games/<game>/run.sh`. Keep behaviour for one game behind options of `convert_app.py`.
- Ask the user whether this becomes a project of its own. Two games in one repository share the rules, but also the risk of sharing something by mistake.
- Carry over the rules from `CLAUDE.md`: read-only install, nothing of the game in git, a save is backed up before every install.
- Write down the failures you expect, in the order they should appear, as `docs/known-gaps.md` does. Mark facts as Seen, Predicted or Unknown.

What only fits Mina, and must not be copied over: the eleven patches (`scripts/run.sh`, `scripts/lib.sh`), `scripts/steam-cloud.json`, the save folder and program name in `test-on-iphone/scripts/phone.sh`, and everything in `ipa/` that is tied to one Steam build.

## 3. Go in this order

Each step rules out a kind of problem, so a failure points at something new.

1. **A stand-in app in the simulator** that makes the game's startup calls with the same libraries. Finds startup crashes in minutes instead of installs.
2. **The converter's test app on the device** (`converter/probe`). Proves signing and installing.
3. **The game starts.** Expect crashes and hangs. Use the `diagnose-game` skill.
4. **Picture, then sound, then input.**
5. **A save survives a restart.** From then on it's precious.
6. **Memory:** idle, playing, folding or switching apps. Measure early, because a leak takes minutes to show.
7. **Comfort:** button prompts, touch controls, screen shape, icon, cloud saves.
8. **Other people:** a script that makes the app from their own copy. Never the app itself.

Test the riskiest assumption first and as cheaply as you can. After each step, tell the user what works and what comes next, and let them decide on installs, sign-ins, downloads and anything shared.
