# What the Mac game is made of

Research from 25 December 2026. Run `scripts/inspect.sh` to check it against your copy, since updates can change any of this.

## The app

| Fact | Status | Source |
|---|---|---|
| Needs an M1 or newer, macOS 11 or later | Seen | [Steam](https://store.steampowered.com/app/1875580/) |
| One program, `Contents/MacOS/MinaTheHollower` (17 MB on GOG), plus `libsteam_api.dylib`. No frameworks | Seen, GOG 1.0.6 | [GOG file list](https://www.gogdb.org/manifest/8f42f0f9e53a11665a442ce326b3d4f6) |
| Our Steam copy (build 24161969, "Ver. 1.0.6") is arm64 only, 17,367,888 bytes. An October 2026 Steam build was universal, 37,315,696 bytes | Seen | `reports/game.txt`, mina-recomp `README.md` |
| Data is 107 `.yc` files in `Contents/Resources/data`, about 870 MB, of which 630 MB is one music file | Seen | GOG file list, mina-recomp `docs/PLAN.md` |
| Not stripped: 37,176 symbols | Seen | `reports/game.txt` |
| Custom C++ engine ("gothic"), no scripting runtime and no JIT mentioned | Seen | mina-recomp `docs/PLAN.md` |
| Draws with Metal directly | Seen | mina-recomp, PortMaster |
| SDL2 is built into the program, not a separate library | Seen | mina-recomp, PortMaster |
| SDL2 2.30 or later (it has the Steam virtual gamepad code). No version string; the 2.32.10 source matched wherever we compared it | Seen | our copy |
| SDL2's GameController driver is compiled out: `IOS_JoystickInit` is empty and nothing links GameController. See gap 5 | Seen | our copy |
| Shaders are precompiled Metal libraries: 117 inside `shaders.pak.yc`, stored uncompressed. All are marked macOS, `file` calls them version 1.2.2 | Seen | our copy |
| Uses 9 Steam functions | Seen | mina-recomp `docs/PLAN.md` |

mina-recomp's plan calls the shaders "MSL", but its own shader tool and PortMaster both unpack compiled libraries, so go with compiled.

**Why this is a good candidate:** iOS forbids JIT, and there is none here. The code is already arm64, the graphics are already Metal, and there are almost no libraries to deal with. The main cost is that SDL2 can't be swapped for its iOS version the way the Hades II port did, because it is inside the program.

## Metal calls the game makes

From the call table in mina-recomp's `runtime/src/metal.c`. The Mac-only ones matter most:

- `setDisplaySyncEnabled:` on the layer. The converter absorbs it.
- `synchronizeTexture:slice:level:` on a blit encoder, in one place that looks like screenshot code. The converter only absorbs Mac-only methods on the device and the layer, so this one isn't covered.
- `didModifyRange:` isn't used by our copy.
- Managed storage mode, if used. The converter turns it into shared.
- `newLibraryWithData:error:` for every shader. See gap 3.
- Depth/stencil is format 260 (`Depth32Float_Stencil8`), which iOS supports. Format 255 isn't used by `ycDepthTarget::Init`.

## Steam

- GOG's Mac build ships the same `libsteam_api.dylib` and is sold DRM-free, so that build runs without Steam too.
- **Seen** on this Mac, 25 December 2026: with Steam quit, our Steam copy shows "Steam Not Found", says it will use local save data, then loads and plays. The phone showed the same message. It is only a notice: `MessagePromptManager::Update` switches to local saves first, and closing it leads to the same place as never showing it. `scripts/run.sh` now skips the display (`notice`); Steam is still reported as missing. It doesn't import `SteamAPI_RestartAppIfNecessary`.
- Steam Cloud: the game's own sync needs a Steam client, so it does nothing on the phone. Our own sync does the work (gap 9).
- **Predicted** from the game's code (`ycUserProfile::WriteSaveFile`): it stores `saveData.yc`, `saveData.bak.yc` and `input.yc` (button settings) in Steam Cloud under those bare names. `gamePrefs.yc` stays local. Check against Steam's list after the first upload from a computer.

## Saves

- Windows saves are in `%APPDATA%\Yacht Club Games\Mina the Hollower` ([guide](https://tposegaming.com/how-to-save-in-mina-the-hollower/)).
- **Seen** on this Mac: `~/Library/Application Support/Yacht Club Games/Mina the Hollower`. **Seen** on the iPhone: the same path inside the app's container, and the save loads after closing and reopening the game. It also survives reinstalling over the top. Deleting the app deletes it, so keep a copy (`devicectl device copy from`).
- **Seen** on the iPhone: one `saveData.yc` holds all 10 profiles. It's text, and `fPlayTime` in it is the time the profile menu shows. The menu can also copy and delete profiles.
- **Seen** in our backups, which hold 10 different saves: `saveData.bak.yc` is only the save before the current one, mostly 2 to 40 seconds of play older, at most 5 minutes. The game writes it first, then `saveData.yc`, by emptying the file and filling it again. It saves at checkpoints and on entering a room, so the last ten saves can cover just a few minutes.
- **Predicted** from the game's code (`SaveManager::ReadSaveData`, `MessagePrompt::Update`): if the save can't be loaded, a message offers to load the `.bak` file. The game keeps no other backups. Ours are in gap 11.

## Other ports of this same Mac program

They prove the program can run away from macOS, and they document it well. None of them is an iPhone port.

- [PortMaster](https://github.com/PortsMaster/PortMaster-New/tree/main/ports/mina): Linux handhelds. Loads the Mac program directly and replaces its graphics.
- [mina-recomp](https://github.com/HenryKun55/mina-recomp): PS Vita. Translates the arm64 code to C.
- [mina-hollower-android](https://github.com/GASQBDUV/mina-hollower-android): Android. Appeared in search on 25 December 2026, but the page is gone (404). We don't know why.

Separately, [nxnative](https://github.com/InfernoWolf19/nxnative) lists the Switch 2 version among games it runs on iPhone. It needs your own Switch game dump, so it's a different route.
