# What will probably break

Worked out by comparing the converter (macos-on-ios `c2562a3`), SDL2 2.32.10 and the other ports of this game. **None of it has been tested on a device.** The game has SDL2 2.30 or later, exact version unknown, so line numbers may be slightly off.

Ordered roughly by when you'd hit them.

Checked against our own copy of the game on 25 December 2026 by reading its code, still without a device. Gaps 0 and 5 came out of that, and gaps 2, 3 and 6 were corrected.

## 0. Two crashes the converter doesn't know about

**Predicted, high confidence. Both are in the game's own code.**

- **At startup, before audio.** SDL2's `Cocoa_InitModes` asks for the display's name with `IODisplayCreateInfoDictionary` and passes the result to `CFRelease` without checking it. iOS lacks that function, so the converter's stub returns NULL, and `CFRelease(NULL)` crashes. Fix: add it to `converter/shim/overrides/IOKit.m`, returning an empty dictionary.
- **Soon after the window opens.** The game's main thread sits in `SDL_WaitEvent`. When anything adds an event, SDL2 wakes it with `+[NSEvent otherEventWithType:...]` and `postEvent:atStart:`. The shim has no such `NSEvent` method, so it returns nil, and the shim then inserts nil into an array, which throws. Fix in `AppKit.m`: add the method, ignore nil in `postEvent:`, lock the event queue (other threads post to it), and wake the main run loop. Without the wake, events can wait up to 0.25 s.

## 1. Audio: crash or silence

**Predicted, high confidence.**

- **Why:** SDL2's Mac audio code asks the system about audio devices with `AudioObjectGetPropertyData`. Those calls exist on iOS, but the Hades II port found that making them crashes the app (`EXC_BREAKPOINT` in `BTAudioHALPlugin`). macos-on-ios has no CoreAudio shim.
- **Fix:** add `converter/shim/overrides/CoreAudio.m` that answers from a fixed table and never calls the real thing. Start from `reference/hades2-ios/shims/CoreAudioMac/CoreAudioMac.c` (MIT). It covers the default output device, device list, name, unique ID and sample rate.
- **SDL2 also needs these, which that file doesn't answer:**

| Property | Code | Answer |
|---|---|---|
| `kAudioDevicePropertyDeviceIsAlive` | `livn` | `UInt32` 1. Without it SDL2 refuses to open audio |
| `kAudioDevicePropertyHogMode` | `oink` | `pid_t` -1, or an error, which SDL2 accepts |
| `kAudioDevicePropertyStreamConfiguration` | `slay` | One 2-channel buffer for output, none for input |
| `kAudioHardwarePropertyDefaultInputDevice` | `dIn ` | An error is fine unless the game records |

- **Second half:** SDL2 then calls `AudioQueueSetProperty` with `kAudioQueueProperty_CurrentDevice` (`aqcd`) and gives up on audio if that fails. The made-up device ID will probably be rejected, so add an `AudioToolbox.m` override that returns success for that one property and passes everything else through.
- **Where:** SDL2 `src/audio/coreaudio/SDL_coreaudio.m`, `prepare_device` and `assign_device_to_audioqueue`.

## 2. Wrong size or position on the screen

**Predicted, high confidence for the scale problems.**

- **The game's view should fill the window after all.** An earlier version of this doc said it wouldn't. `addSubview:` doesn't resize it, but `layoutSubviews` in `ShimHostView` sets every sublayer, including the inner view's, to full size. The drawable size could still be out of date, because SDL2 only updates it on a resize event.
- **Some black bars are normal.** On a 16:10 Mac screen the title screen has bars above and below, so the game keeps its own shape. Expect them on the phone too.
- **Phone scale.** The shim assumes 2 pixels per point (`CoreGraphics.m` lines 39, 40 and 44). Most iPhones use 3, so SDL2 will think the display is 1.5 times larger than the window. Fix: use the screen's real scale.
- **Mismatched resolution.** `convertSizeToBacking:` and `convertRectToBacking:` aren't implemented, so SDL2 sets a 1x drawable. The shim's layout then sets the layer's `contentsScale` to 3, and the game sizes its own buffers from that number. Best case it's soft, worst case the sizes disagree. Fix: add both, multiplying by `backingScaleFactor`.
- **Folding phone.** The connected iPhone reports `iPhone19,4`, the same as the iPhone Duo simulator: 1398x2034 closed, 2007x2853 open, both 3x. The shim measures the screen once at load and never tells the game about later size changes, so start with one posture and don't fold while playing. `UIRequiresFullScreen` in `Info-ios.plist` may also cause black bars when open.

## 3. Shaders rejected

**Uncertain.**

- **Symptom:** a black screen, with `SHIM Metal newLibraryWithData ... FAILED` in the log.
- **Why:** iOS can refuse shader libraries compiled for the Mac. Hades II had to rebuild all of its shaders. macos-on-ios says newer Mac libraries load and older ones are retried with the platform flag changed.
- **If the retry isn't enough:** rejected libraries are saved to `Documents/shimdump/` on the phone. Rebuild them the way `reference/hades2-ios/tools/metallib_port.py` does. That needs Xcode's Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`).
- **Our copy:** all 117 libraries are marked macOS in the header byte the shim's retry clears, so the retry applies to every one. They sit uncompressed in `shaders.pak.yc`. If they need rebuilding, substitute them in the shim's `newLibraryWithData:` hook, matched by hash, to avoid repacking the file. The Metal toolchain is already installed here.

## 4. Portrait instead of landscape

**Predicted, iPhone only.**

- `converter/shim/Info-ios.plist` doesn't set `UISupportedInterfaceOrientations`. Add landscape left and right, as `reference/hades2-ios/app/Info.plist` does.

## 5. Controllers don't work at all

**Predicted, high confidence.**

- **Why:** SDL2 normally has three ways to read a controller on the Mac. The one that uses Apple's GameController framework is compiled out of this game (`IOS_JoystickInit` does nothing, and nothing links GameController). The other two open the hardware through `IOHIDManager`, which iOS doesn't allow ordinary apps to do for controllers.
- **Quick fix:** read the controller with GameController in the shim and send the game key presses. The shim already turns a hardware keyboard into Mac key events, and the game has keyboard controls. Costs analog input, rumble and controller button icons.
- **Full fix:** make `IOKit.m` present the controller as a made-up HID gamepad through the `IOHIDManager` and `IOHIDDevice` calls SDL2 makes, so the game sees a real controller.
- **Not a problem:** the app's category is `public.app-category.games`, so the converter declares controller support. The game sets `SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS`, so SDL2's focus rule doesn't apply.
- **Until then:** test with a Bluetooth keyboard.

## 6. Long sessions run out of memory

**Seen on this game, on other platforms.**

- **What:** PortMaster found that the Mac version never reuses some graphics upload buffers and leaks about 26 MB a minute, even when idle. A 2 GB handheld ran out in under an hour. Their notes are from June 2026. The code they describe is unchanged in our copy.
- **On a phone:** iOS closes apps that pass their memory limit. The converter's notes put that at about 5 GB on an iPad Pro, and smaller phones allow less.
- **Check first:** the `SHIM STATS` line prints memory once a second. Leave the game idle for 10 minutes and compare.
- **Their fix:** in `ycGpuBuffer::Upload(void*)` (symbol `__ZN11ycGpuBuffer6UploadEPv`), replace the one instruction `tbnz w8, #1, +0x1c` (`0x370800e8`) with `nop` (`0xd503201f`). It sends every buffer down the path that frees it.
- **How to apply it:** patch a copy of the app before converting, since the converter re-signs at the end. Search inside that function only, and stop unless there is exactly one match. Our copy has exactly one, at `0x1001e832c`.
- **Also possible:** `--entitlement com.apple.developer.kernel.increased-memory-limit` raises the limit. The profile has to include it, so set `ENTITLEMENTS` in `.env`.

## 7. Touch only works as a mouse

**Seen in the converter's source.**

- Use a controller until everything else works. After that, either draw on-screen controls (`reference/hades2-ios/shims/AppKit/TouchControls.m`) or try Apple's `GCVirtualController`, which appears to apps as a normal controller.

## 8. Closed when you switch apps

**Predicted.**

- iOS kills apps that keep drawing in the background. The shim sends the Mac "hidden" and "inactive" notifications, but this game may not stop for them. `reference/hades2-ios` blocks inside the event poll while in the background, and the same idea fits `nextEventMatchingMask:` here.

## Missing calls that should be harmless

SDL2 also uses menus, cursors, the clipboard, drag and drop, window levels, minimize and zoom, Apple events and keyboard layout lookups. The shim logs these as `SHIM MISSING` and returns nothing. Don't spend time on them unless a crash points there.
