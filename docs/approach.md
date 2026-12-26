# How the conversion works

An arm64 Mac program and an arm64 iPhone program use the same instructions. iOS refuses the Mac one because of its label, its signature, and the Mac-only libraries it asks for. So:

1. Copy the app and keep only the arm64 code.
2. Relabel it from macOS to iOS and fix the library paths.
3. For each Mac-only library, add a small stand-in (a "shim") that passes through to the iOS version and fills in what's missing.
4. Sign it with your own developer certificate and install it.

The game's own code is changed in only ten short places: a memory leak, a message at every start, and the height of the picture. `scripts/run.sh` and `scripts/lib.sh` explain each one.

## The converter: macos-on-ios

[zorrobyte/macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public) does all of this and works on any Mac app. Its author reports Cyberpunk 2077 playable on an iPad Pro.

What it already handles that this game needs:

- **Games that run their own loop.** SDL2 never hands control to the system; it polls for events. The shim starts the iOS side on a separate stack at the first poll and then switches back (`shim/overrides/AppKit.m`, line 504 onward).
- **Mac-only Metal.** Managed storage, Mac GPU family checks and Mac-only methods.
- **Mac shaders.** Retries a rejected shader library with its platform flag changed.
- **File paths.** The game still finds `Contents/Resources` where it expects it.

What it lacked for this game is in `known-gaps.md`, with our additions. Before this project it had only been reported working on an iPad.

## Second reference: hades2-ios

[Neeeser/hades2-ios](https://github.com/Neeeser/hades2-ios) runs the Mac version of Hades II on an iPhone. It's built for that one game, but `docs/HOW_IT_WORKS.md` lists every failure they met, with diagnosis and fix. Read it before debugging. The most useful parts here:

- `shims/CoreAudioMac/CoreAudioMac.c`: the audio fix for gap 1
- `tools/metallib_port.py`: rebuilds Mac shaders for iOS
- `shims/AppKit/TouchControls.m`: on-screen controls

## Alternatives

| Option | When it makes sense | Catch |
|---|---|---|
| [MachPad](https://github.com/JUNQINGV587/MachPad) | Converting from Linux, or with a free Apple ID | Fork of the same converter. Tested on one iPad Pro |
| [MachBox](https://github.com/fwordnvidia/MachBox) | A ready-made app that runs Mac games on the phone | Very new, and not audited. Don't give it a Steam login. Useful as a comparison: it has audio and OpenGL shims that macos-on-ios lacks |
| Ask Yacht Club Games for an iOS version | Always worth doing | Out of our hands |

## Faster installs

Not tried with this game. Each install copies the full 870 MB of data. After the first successful launch, the data can be pushed once and left out of the app:

```sh
CONVERT_ARGS="--exclude Resources/data --redirect /Resources/data=Documents/data" scripts/run.sh
```

Copy `Contents/Resources/data` to `Documents/data` in the app's container with `xcrun devicectl device copy to`. `converter/games/cyberpunk/README.md` shows the full command. Deleting the app from the phone deletes that copy.
