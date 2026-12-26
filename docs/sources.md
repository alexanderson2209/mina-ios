# Sources

Checked 25 December 2026. `setup.sh` downloads the exact versions below.

## Code

| Project | Used for | Version | License |
|---|---|---|---|
| [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) | The converter | `c2562a333d4de4c08da4ceb4a4f1485bddb84e04` | MIT |
| [hades2-ios](https://github.com/Neeeser/hades2-ios) | Audio shim, shader rebuild, failure notes | `7b6a868e31e0b6ffc4a8aecf8dd6479906e17692` | MIT |
| [mina-recomp](https://github.com/HenryKun55/mina-recomp) | Facts about the program | `5d54a952d4db6ae93b263fd7491af186fbba6782` | No license file: read only |
| [PortMaster, ports/mina](https://github.com/PortsMaster/PortMaster-New/tree/main/ports/mina) | Memory leak, shaders, Steam and GOG steps | `5b5463bcd5089e12dd44922de8a2c34b37bf37c5` | Machismo parts GPL v3: read only |
| [SDL2](https://github.com/libsdl-org/SDL/tree/release-2.32.10) | Comparing Mac calls with the shim | `5d249570393f7a37e037abf22cd6012a4cc56a71` (2.32.10) | zlib |
| [Tolkara](https://github.com/tolkara/tolkara) | How it checks an upload to Steam Cloud | not downloaded | MIT |
| [DepotDownloader](https://github.com/SteamRE/DepotDownloader) | Downloads the game for the script. Not included, fetched from its own page | 3.4.0 | GPL-2.0 |
| [MachPad](https://github.com/JUNQINGV587/MachPad) | Alternative, not downloaded | `35f7bf46cf0a57589ccd8d1fefd4e0ba9106f0f6` | MIT |
| [MachBox](https://github.com/fwordnvidia/MachBox) | Alternative, not downloaded | `ba5a7b614f11c190d7fcfff51cffebd7e7ebecf7` | Mixed, GPL v3 and MIT |

## Pages

- [Steam store page](https://store.steampowered.com/app/1875580/): requirements
- [GOG store page](https://www.gog.com/en/game/mina_the_hollower): DRM-free version
- [GOG Mac build 1.0.6](https://www.gogdb.org/product/1413488655/build/59751338768204126) and [its file list](https://www.gogdb.org/manifest/8f42f0f9e53a11665a442ce326b3d4f6)
- [Save locations](https://tposegaming.com/how-to-save-in-mina-the-hollower/): third-party guide, Windows paths only

## Where each finding came from

| Finding | File |
|---|---|
| App loop handling | macos-on-ios `shim/overrides/AppKit.m`, from line 504 |
| Shader retry | macos-on-ios `shim/overrides/AppKit_RuntimeHooks.m`, `ShimLibData` |
| Audio crash and fix | hades2-ios `docs/HOW_IT_WORKS.md` section 4, row 4 |
| Extra audio properties | SDL2 `src/audio/coreaudio/SDL_coreaudio.m`, `prepare_device` |
| Inner view not resizing | macos-on-ios `AppKit.m` lines 214 and 244, SDL2 `src/video/cocoa/SDL_cocoametalview.m` |
| 2x scale assumption | macos-on-ios `shim/overrides/CoreGraphics.m` lines 39, 40 and 44 |
| Controller focus rule | SDL2 `src/joystick/SDL_joystick.c`, `SDL_PrivateJoystickShouldIgnoreEvent` |
| Memory leak and patch | PortMaster `ports/mina/mina/conf/patches/gothic.conf` |
| Metal call list | mina-recomp `runtime/src/metal.c`, method tables near line 3741 |
