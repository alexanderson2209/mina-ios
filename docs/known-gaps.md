# Known gaps: what broke, or might

Every problem we expected or met, with its cause and fix. It began as a list of predictions, and most of them are solved now. For a summary without the technical part, see [port.md](port.md).

Worked out by comparing the converter (macos-on-ios `c2562a3`), SDL2 2.32.10 and the other ports of this game. Predictions unless marked **Seen**. The game has SDL2 2.30 or later, exact version unknown, so line numbers may be slightly off.

Ordered roughly by when you'd hit them.

Checked against our own copy of the game on 25 December 2026 by reading its code, still without a device. Gaps 0 and 5 came out of that, and gaps 2, 3 and 6 were corrected.

**Status words.** *Written* means the fix is in `converter/` and worked in the iPhone Duo simulator with a small stand-in app: SDL2 2.32.10 built without GameController, doing the same startup, window, audio and event calls as the game. The game now runs on the iPhone with all of these in place, but only what's marked **Seen on the iPhone** has been confirmed there.

## 0. Startup crashes the converter doesn't know about

**Seen on the iPhone:** with these in place the game starts, 6 launches out of 6. The first four are in SDL2 code the game contains. The last two were converter bugs that only the real game showed.

- **Display name.** `Cocoa_InitModes` passes the result of `IODisplayCreateInfoDictionary` to `CFRelease` without checking it. iOS lacks the function, so the stub returned NULL. Now in `IOKit.m`.
- **Display mode object.** SDL2 puts the current mode in an array that retains it, but the shim's mode was a plain C struct. It's now a real object (`CoreGraphics.m`).
- **Pixel format.** `GetDisplayMode` compares and releases the result of `CGDisplayModeCopyPixelEncoding` unchecked, and that was a NULL stub too. Now returns the 32-bit format Macs report (`CoreGraphics.m`).
- **Waking the main thread.** The game's main thread sits in `SDL_WaitEvent`, and SDL2 wakes it from other threads with `+[NSEvent otherEventWithType:...]` and `postEvent:atStart:`. The shim lacked the first, and the nil went into an array. `AppKit.m` now has the method, ignores nil, locks the queue and wakes the run loop. 40 of 40 events from another thread arrived within 0.2 ms.
- **Deadlock while loading.** `libSystem.m` hooks file checks as it loads. The first `NSBundle.mainBundle` call after that checks files while holding a lock, and the hook called `mainBundle` again. It's now called once before the hooks go in.
- **Stuck making the window (0 fps, almost no CPU).** The game thread makes its window with a `dispatch_sync` to the main thread while UIKit is still starting on its own stack. The full-screen signal SDL2 waits for was sent through the main queue, which that same job was blocking. And if the switch back to the game's stack happened mid-job, the main queue was blocked for good. Both are fixed in `AppKit.m` (`toggleFullScreen:`, `gPollDepth`).

## 1. Audio: crash or silence

**Seen on the iPhone, works.** The user hears the game's sound during play, and the device crash didn't happen. It also plays with the silent switch on.

- **Why:** SDL2's Mac audio code asks about audio devices with `AudioObjectGetPropertyData`. Those calls exist on iOS, but the Hades II port found that making them crashes the app (`EXC_BREAKPOINT` in `BTAudioHALPlugin`).
- **`CoreAudio.m`** answers from a fixed table describing one output device and never calls the real thing. An unknown question is logged as `SHIM CoreAudio: no answer for property`; add it there. It also sets the audio session to play with the silent switch on.
- **`AudioToolbox.m`** accepts `kAudioQueueProperty_CurrentDevice` (`aqcd`), which would reject the made-up device, and passes everything else through.
- **If opening audio fails**, the game falls back to a silent output, so expect silence, not a crash.
- **Where:** SDL2 `src/audio/coreaudio/SDL_coreaudio.m`, `prepare_device` and `assign_device_to_audioqueue`.

## 2. Wrong size or position on the screen

**Seen on the iPhone, works** open and closed. Open, screenshots show a 16:9 picture with square game pixels and black bars above and below. Closed, the user saw nothing wrong. Folding and unfolding mid-game resizes it within a second, but see gap 6 for the memory it costs.

- **The game's view should fill the window after all.** An earlier version of this doc said it wouldn't. `addSubview:` doesn't resize it, but `layoutSubviews` in `ShimHostView` sets every sublayer, including the inner view's, to full size. The drawable size could still be out of date, because SDL2 only updates it on a resize event.
- **Fits the picture to the screen. Seen on the iPhone, open.** The game draws 256 columns by 144 rows at a whole-number size, then stretches the result until it touches two edges of the window. `picture_rows` in `scripts/lib.sh` makes it read the number of rows from its own variable, and `AppKit_Picture.m` sets that to what fits, up to 196, also after folding or turning. `ROWS=144 scripts/run.sh` gives the original. Seen: 180 rows on the open Duo, which fills the screen, 176 at the size of the closed one, and the size following a changed window during play. Calculated: iPhone 16 146, iPads up to 192. Things to expect: above 196 rows the intro's red background shows past its black bars. Not checked: the closed screen by eye, boss rooms, dialogue, the map.
- **Small rooms slid up and down. Seen on the iPhone, fixed.** Many rooms are 128 rows tall, made for 144 rows with 16 for the status bar. With 162 rows they are smaller than the view, the camera's upper and lower limits swap places, and the room started anywhere from row 9 to row 27 depending on where Mina stood. The last patch in `picture_rows` centers such a room and leaves the others alone. The space around it was black in most rooms, see the next point.
- **Black bars around small rooms, as soon as a room change ended. Seen on the iPhone, fixed.** The world around a room is loaded and drawn, but `BlackBorder::UpdateRender` paints a black strip along each of the room's four edges, except while a room change is running. On a Mac the upper and lower strips are mostly out of view. A patch in `picture_rows` leaves out those two. Seen in two rooms of the Eastern Heath. Not checked since: the first docks room and the burrow, which had black around them before, houses and boss rooms. Some may have nothing to show there, or something the game meant to hide.
- **Round corners cut off the status bar. Seen on the iPhone, fixed for the open screen.** The user couldn't see the whole last zero. The open Duo's corners have a radius of 55 points, and screenshots don't show them. `AppKit_Picture.m` now asks iOS for the radius and moves the status bar up until it is clear, 9 rows on the open Duo. The world goes on behind and below it. The black bar behind it is now 75% opaque (last patch in `picture_rows`): without it, the numbers were hard to read in front of trees. `AppKit_CropImage.m` cuts it down to three pieces, behind the items, the health and the numbers, while the game uploads its image. If the health bar gets longer than the 56 columns of its piece later in the game, its ends stick out of the dark piece. Mina can stand partly behind the bar at a room's lower exit. The closed Duo has corners of 8 points along the hinge and 59 on the other side, so its picture depends on which way it's held (tried in the simulator).
- **Some black bars are normal.** On a 16:10 Mac screen the title screen has bars above and below, so the game keeps its own shape. Expect them on the phone too.
- **Phone scale. Written.** The shim assumed 2 pixels per point; it now uses the screen's own scale. `CGDisplayPixelsWide/High` also return points now, as a real Retina Mac does. SDL2 places the window and mouse with them.
- **Mismatched resolution. Written.** `convertSizeToBacking:` and `convertRectToBacking:` were missing, so SDL2 set a 1x drawable. In the simulator the drawable is now 2034x1398 for a 678x466 window, the full 3x.
- **Folding phone. Written.** The connected iPhone reports `iPhone19,4`, the same as the iPhone Duo simulator. The shim now tells the app when the screen changes size. Opening and closing the simulator took the stand-in app from 678x466 to 951x669 points and back, filling the screen each time with no black bars. The game may still not like it mid-play.
- **Camera hole.** On the closed screen it sits near a corner and may cover a little of the picture.
- **Watch for:** one closed-screen screenshot, about 6 seconds after launch, was mostly white with a broken green block. It didn't happen again on the next launch. Cause unknown.

## 3. Shaders rejected

**Seen on the iPhone:** the shim's retry works. The log shows `Mac metallib retried as iOS -> ok` and no failures up to the title screen. Later areas may load more shaders.

- **Symptom if it comes back:** a black screen, with `SHIM Metal newLibraryWithData ... FAILED` in the log.
- **Why:** iOS can refuse shader libraries compiled for the Mac. Hades II had to rebuild all of its shaders. macos-on-ios says newer Mac libraries load and older ones are retried with the platform flag changed.
- **If the retry isn't enough:** rejected libraries are saved to `Documents/shimdump/` on the phone. Rebuild them the way `reference/hades2-ios/tools/metallib_port.py` does. That needs Xcode's Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`).
- **Our copy:** all 117 libraries are marked macOS in the header byte the shim's retry clears, so the retry applies to every one. They sit uncompressed in `shaders.pak.yc`. If they need rebuilding, substitute them in the shim's `newLibraryWithData:` hook, matched by hash, to avoid repacking the file. The Metal toolchain is already installed here.

## 4. Portrait instead of landscape

**Written.** `converter/shim/Info-ios.plist` now allows only landscape left and right.

## 5. Controllers don't work at all

**Seen on the iPhone, fixed.** The prediction was right, and there was a second cause (below).

- **Why:** SDL2 normally has three ways to read a controller on the Mac. The one that uses Apple's GameController framework is compiled out of this game (`IOS_JoystickInit` does nothing, and nothing links GameController). The other two open the hardware through `IOHIDManager`, which iOS doesn't allow ordinary apps to do for controllers.
- **Seen on the iPhone, fixed:** an 8BitDo Ultimate MG connected, but no press reached the game. A method trace showed UIKit getting every press and passing it up to UIApplication, where it was dropped because GameController had never registered for controller events (`-[UIApplication _setHIDGameControllerEventObserver:onQueue:]`). GameController's launch work waits in the main queue, and SDL runs that queue while looking for controllers, which was before the first event poll started UIKit. So there was no UIApplication to register with.
- **Fix:** `finishLaunching` and `setDelegate:` in `AppKit.m` now start UIKit, which comes before SDL's controller setup. After that the registration shows up in the trace, the handler fires, and the user confirmed the controller works in the game.
- **Tried, not enough alone:** a `GCEventViewController` as root view controller, and making our own files wait for UIKit before using GameController. Both are still in; whether they're needed is untested. Hiding the controller from the game's own `IOHIDManager` code made no difference and was removed.
- **Tracing input:** `CONVERT_ARGS="--trace UIApplication._handleGameControllerEvent: --trace UIApplication._setHIDGameControllerEventObserver:onQueue:" scripts/run.sh` shows whether presses arrive and whether GameController registered.
- **Reading the log:** `held` in `SHIM STATS` is how many buttons iOS says are down. `SHIM GC gamepad handler fired` means the shim got a press, `SHIM press dropped` means UIKit got it instead, and `delivered` in `SHIM polls` counts events the game took.
- **The game sees a real controller now. Seen on the iPhone.** `IOKit_Controller.m` answers the `IOHIDManager` calls SDL2 makes with one made-up pad: the connected controller, or the on-screen buttons. The game shows A and B prompts instead of keys. PlayStation pads are shown to it as a DualShock 4 (SDL2 has no Mac layout for a DualSense) and Switch Pro as itself; both untested. No rumble.
- **Version number matters:** SDL2 on a Mac takes an Xbox 360 pad with version 0 for Steam's virtual pad and ignores it, so ours says 1.14, like a real one.
- **Testing without a controller:** `PAD_TEST="a@10,down@14" scripts/run.sh` presses buttons at those seconds. With `PAD_TEST=live`, press one with `xcrun devicectl device notification post --device <UDID> --name shim.pad.a`. `SHIM SDL` in the log says what SDL2 made of the pad.
- **Older way, still there:** `--controller-keys` sends key presses instead (`AppKit_ControllerKeys.m`), and turns the pad off.
- **Not a problem:** the app's category is `public.app-category.games`, so the converter declares controller support. The game sets `SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS`, so SDL2's focus rule doesn't apply.

## 6. Long sessions run out of memory

**Fixed for the title screen, seen on the iPhone.** Memory grew about 1 MB a second at idle and would have hit this phone's limit in about 35 minutes. Two separate bugs kept the same graphics buffers alive, one new one each frame, so fixing either alone changed nothing:

| Build | Growth at idle, 60 fps |
|---|---|
| Neither fix | 0.98 MB/s |
| Game patch only | 0.96 MB/s |
| Converter fix only | 0.99 MB/s |
| Both | none in 62 seconds (1,269 MB) |

- **The game's bug.** PortMaster found that the Mac version puts some used upload buffers on a list for reuse but never takes any back. In `ycGpuBuffer::Upload(void*)`, `tbnz w8, #1` chooses the list; replacing it with `nop` sends every buffer to the cleanup job that frees it. `scripts/run.sh` applies this to the converted copy with `--patch-function`, which stops the build unless that function contains the instruction exactly once. If a game update trips it, look at the function again; don't just change the number.
- **The converter's bug.** Its wrappers around `newBufferWithLength:` and the two similar calls also autoreleased each buffer. The game thread never drains its autorelease pool, so none were freed. Fixed in `AppKit_RuntimeHooks.m` with `NS_RETURNS_RETAINED`. Any new wrapper around a `new...` method needs the same.
- **Limit:** iOS allows this app about 3.3 GB on this iPhone (memory used plus `avail` in the log).
- **Still to check:** memory during real play, moving between areas. The `SHIM STATS` line prints it every second.
- **If more room is needed:** `--entitlement com.apple.developer.kernel.increased-memory-limit` raises the limit. The profile has to include it, so set `ENTITLEMENTS` in `.env`. The wildcard profile used so far can't, so Xcode would register an app ID for the game.

**Seen on the iPhone, fixed: each size change cost about 100 MB.** Folding the phone, or switching apps (iOS briefly resizes the app in the background), makes the game call `ycRenderWindow::InitSwapChain`. That creates a new SDL Metal view each time and never destroys the old one, whose layer keeps a set of screen-sized images. `replaceOldMetalViewsWith:` in `AppKit.m` now removes the old view and releases it, as SDL's own `Cocoa_Metal_DestroyView` would.

- **Measured** with `RESIZE_TEST`, four shrink-and-restore cycles at the "Steam Not Found" message, the first screen (not yet with a real fold or during play): 1,408 to 1,807 MB without the fix (`keep`), 1,407 MB after every cycle with it.
- **To repeat:** `RESIZE_TEST=1 scripts/run.sh 46`, or `RESIZE_TEST=keep` for the old behaviour.

## 7. Touch only works as a mouse

**On-screen buttons written, seen drawn on the iPhone; not yet tried with real thumbs.** `AppKit_TouchControls.m` (`--touch-controls`, on in `scripts/run.sh`) shows a stick, A B X Y, LB LT RB RT, Back and Start while no controller is connected, and hides them when one connects. They drive the pad from gap 5, so the prompts match. A touch anywhere else is still a mouse click.

## 8. Closed when you switch apps

**Seen on the iPhone: a short switch works.** The game came back after 6 seconds in the background. Longer switches haven't been measured.

- **Seen on the iPhone: nothing is drawn in the background.** Leaving the app starts a Steam Cloud upload that can keep it awake for about 18 seconds, and the game would have gone on drawing. `AppKit_Background.m` holds its one drawing thread in `nextDrawable`, and the game's logic then waits for that thread. Kept awake on purpose for 8 seconds, the game went from 60 fps and 19% of a core to 0 fps and 0 to 1%, and came back at 60 when reopened. Blocking the event poll, as `reference/hades2-ios` does, wouldn't be enough, because this game runs and draws on threads of its own. A real upload went through during the pause.

## 9. Steam Cloud saves

**Seen on the iPhone:** the sign-in offer, and the game starting after it. The user signed in with a real account and approved the first upload, and quitting from the title's Exit uploads the save. So do the check every two minutes during play and leaving the game without quitting, even when it's then closed by force. The user also played on the iPhone and then on a PC, and the save moved between the two.

- **Seen on the iPhone: the game quits with `_Exit`** (in `Game::Shutdown`), which skips `atexit`, so the user's first quit uploaded nothing. The `libSystem` shim now calls `ShimBeforeExit` first. It took 5 seconds.
- What the sync did is in `Library/Application Support/SteamCloud/log.txt` in the app's folder, without account details. `last-sync.json` next to it has the checksums Steam confirmed.

- **Seen on the iPhone: the Steam app won't approve a sign-in link opened on its own phone.** It opens, then says "For security purposes, please scan the Steam QR code again." That is Steam's protection, so don't work around it. On one phone, sign in with the account name and password, then approve in the Steam app or type a Steam Guard code (Madeira does the same). The QR code stays for a Steam app on another device. The password is encrypted with Steam's key, and never saved or logged.
- **Seen in the simulator (iOS 27.3): iOS has two ways to fill in a saved login, and only one does both fields.** Passwords, above the keyboard, fills in name and password together and offers "Use & Add App", with no website link needed. AutoFill in a field's own menu opens the login and inserts one field at a time, with no such offer. The user had to fill in twice, which matches the second way; that it was the way they used is a guess. The sign-in text now points to Passwords. Leave AutoFill in the menu: for a while after something was copied, iOS puts a paste suggestion where the Passwords button goes, so the menu is then the only way. The converted game's focus view and bundle path make no difference to either.

- Turned on by `convert_app.py --steam-cloud scripts/steam-cloud.json`. Code: `AppKit_SteamCloud.m` (screens and timing), `AppKit_SteamCloudCore.m` (rules and connection), `ShimCloud.h`.
- Runs before the game reads its save. The side that changed since the last sync wins; if both changed, it asks. The first upload to an empty cloud asks too and lists the files.
- Uploads on leaving the app, on quitting, and every two minutes if the save changed. Anything that needs a decision waits for the next start.
- Never deletes a save on either side. What it replaces goes to `Documents/Cloud Save Backups` in the app's folder. It stops if Steam's list has names it doesn't know, or if a save is unfinished or damaged.
- `input.yc` isn't synced, so a computer's button settings don't end up on the phone.
- The network block (`AppKit_NetworkBlock.m`) lets only these requests through.
- Holding the app's icon shows "Steam Cloud", to sign in or out.
- Tests: `converter/tools/test_steam_cloud.sh` (rules, on the Mac; `--steam` also contacts Steam without an account) and `converter/tools/test_cloud_screens.sh <simulator> <case>` (screens).

## 10. An app for people without this project

For milestone 9. `ipa/make_ipa.py` turns the person's own copy of the game into an app, with Python alone. `--ipa` makes an unsigned `Mina.ipa`, on any system. `--install` signs it and installs it on the connected device, on a Mac with Xcode; without either it asks, where there is a choice. `scripts/pack.sh` packs it with our libraries, ready-made, into a zip of about 250 KB without game files.

- Only two files need converting: `MinaTheHollower` and `libsteam_api.dylib`. The rest of the game is copied as it is. `convert_app.py --recipe` writes down what it changes in them, and `converter/tools/macho.py` repeats it without Apple's tools.
- **Only for one version of the game** (Steam build 24161969). Every file is checked, and anything else is refused, because the patches and our libraries fit that build. After a game update: run `scripts/pack.sh` again and test. The GOG version hasn't been looked at and will be refused.
- The program files get a signature that vouches for nobody, so that signing tools find a normal file to replace. iOS doesn't accept it. Feather copes with that and with the size (840 MB unpacked). **Unknown:** iloader and Sideloadly.
- The download uses SteamRE's DepotDownloader, a separate program (GPL-2.0, not bundled), with the exact manifest. It asks for the Steam sign-in itself; our script doesn't see it. Steam only gives the files to an account that owns the game. GitHub lists no checksums for its files. The ones in `TOOLS` come from the six files as downloaded on 2026-12-25, so they catch a later change, not something that was wrong that day.
- **Seen:** a real download with the code scanned in the Steam app: 777 MB in about two minutes, and the `Mina.ipa` made from it is identical to the one from the installed game.
- **Seen:** DepotDownloader saves the Steam sign-in after every login, readable, also without `-remember-password` (`IsolatedStorage/.../account.config` in the user's data folder). The script removes the ones a download adds. On Windows 11 none was left after a run either. Where the folder is on Linux comes from .NET's rules, not from trying it.
- DepotDownloader seems to make files at full size before filling them ("Pre-allocating" is in the program), so a stopped download can look complete. The script only trusts a download that finished, and checks the contents while packing.
- **Seen:** apps made on different computers can differ in the four icon files and in the size of the `.ipa`, because newer Pythons on Windows compress with zlib-ng. The pixels and all other files are identical, so compare contents, not the `.ipa` itself.
- **Feather** (2.10.1; the user signs with it). From its source (GPL, facts only): it signs every program file it finds in the app, so also `Mac/Contents/MacOS/libsteam_api.dylib`, and changes nothing else unless asked. "Support Liquid Glass" changes the SDK version in the program files, so leave it off. It copies, unpacks, signs and packs the app again, which needs about 4 GB (estimated). **Seen on the iPhone:** it imports, signs and installs `Mina.ipa`, and the game plays with sound. It added a suffix to the id (`local.mina-ios.5A83-A`), so an update has to be signed with that same id to keep its save.
- `--install` does what `scripts/run.sh` does, without `.env` or `xcodegen`: Xcode gets the profile by building an empty app, then `codesign` and `devicectl`. It takes the only device on a cable and otherwise asks; it also asks if there are certificates of several teams. The id is `com.<team>.minaipa`. **Seen on the iPhone:** 32 seconds from the Steam copy to the installed app.
- **Seen on the iPhone:** the app from `Mina.ipa`, signed with `codesign` and the wildcard profile instead of a signing tool, runs at 60 fps with 1,448 MB, next to the user's own copy.
- Bundle id: `local.mina-ios`, which signing tools usually replace with one of their own. A different id means a separate app with its own save; Steam Cloud carries a save over.

### Set aside: converting on the phone

One app without game files that downloads the game, converts it and signs it on the phone. It works in parts, but needs the person's certificate and private key, so the user chose the script. The code is in `converter/on-phone/`; `patch -p1 < on-phone/shim.patch` in `converter/` puts its hooks back into the shims.

**Seen on the iPhone (19,4, iOS 27.3.1):**

| Code in the app's own storage | Result |
|---|---|
| Signed with the app's certificate, copied in or written by the app itself (Documents, Application Support, Caches, tmp) | runs |
| Signed ad hoc, or not signed | `dlopen` refuses it |
| Signed, then one byte changed | iOS kills the app (signal 9) |
| A Mac program made loadable with `macho.as_library`, signed | runs |
| The real converted game, same way | 60 fps, 1,450 MB, full picture |

Tested on the Mac only: the converter gives the same result as the Mac one, refuses 59 of 59 cut-off files for each program, and `codesign` and OpenSSL accept the signatures it makes with made-up certificates. The setup screens were tried in the simulator with a stand-in for SideStore; a hang after accepting the certificate was fixed but not run to the end again.

- To run it as a signed file, the phone needs the certificate **and its private key**, because converting changes the program and it must be signed after that. A key can't be shipped in the app: it would be ours, and anyone could take it out.
- **From their READMEs, not tried: what similar apps do.** (1) JIT: Madeira, Playport, Porthole, and two of Tolkara's three modes. A debugger on the phone itself prepares memory, so no certificate is asked for. Needs Developer Mode, a pairing (iOS 27 can do it on the phone), LocalDevVPN, and JIT switched on at every start. For Mina it would also need a loader of our own instead of `dlopen`; Tolkara (MIT) has one and reports about 3 MB a second for preparing the code. (2) Signing on the phone with the person's certificate: LiveContainer. (3) CyPort: each person builds the IPA on a Mac with their own copy, so the program is signed with the app and only the data is downloaded. Our script is closest to this.
- **From documentation, not tried:** LiveContainer does this with the certificate SideStore already has, after the person agrees to export it. Its code is AGPL, so take facts only. zsign is MIT. The fallback is to build a complete app on the phone and hand it to SideStore to install.
- `as_library` turns the program into a bundle and shrinks `__PAGEZERO`. The loader finds `LC_MAIN` and calls it. `libsteam_api.dylib` has to be looked up from the game's folder (`@loader_path`), not the app's.
- `SHIM_GAME_DIR` tells the shims where the game is. Without it nothing changes for the normal build.
- The loader starts the game right away. **Unknown:** showing our own screens first and then starting the game without closing the app. The Steam Cloud screens already run before the game reads its save, so that is the place to try.

## 11. Going back to an older save

The game has no history of its own (`docs/game.md`, Saves), and Steam Cloud only has the newest save. So the app keeps dated copies. **Seen on the iPhone**, on a copy of the save: copies at the start, during play, on leaving and on quitting; the list; and going back, after which the game's profile menu showed the older game. **Seen in the simulator:** a restored save goes up to a made-up Steam Cloud without a question. **Not tried yet:** opening the list from the app's icon on the iPhone, and a restored save with the real Steam Cloud.

- Turned on by `convert_app.py --save-history scripts/steam-cloud.json`; it needs no Steam Cloud. Code: `AppKit_SaveHistory.m` (list and timing), `AppKit_SaveHistoryCore.m` (rules), `ShimSaves.h`.
- What stays: the last 10 copies that are at least five minutes apart, and the last copy of each of the last 7 days with one. That's under 2 MB. The game saves too often for "the last ten saves": they'd be gone in minutes.
- Holding the app's icon shows "Restore a Save". The list opens before the game reads its save, and Steam Cloud is checked after it. While the game runs, a message asks to close it first, because it would overwrite the restored save.
- Going back first makes sure that the save in use has a copy, which then stays even if others are close in time. A damaged save is put aside as it is, in a folder ending in `damaged`. If neither works, nothing is replaced.
- Copies are in `Documents/Save History` in the app's folder, named after the time of the save in UTC. `Cloud Save Backups` next to it belongs to Steam Cloud (gap 9). Nothing cleans that one up: 53 folders and 2.3 MB after three days.
- Tests: `converter/tools/test_save_history.sh` (rules, on the Mac) and `converter/tools/test_cloud_screens.sh <simulator> saves` (the list; also `saves-none` and `saves-cloud`).

## Missing calls that should be harmless

SDL2 also uses menus, cursors, the clipboard, drag and drop, window levels, minimize and zoom, Apple events and keyboard layout lookups. The shim logs these as `SHIM MISSING` and returns nothing. Don't spend time on them unless a crash points there.
