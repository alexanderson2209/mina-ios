---
name: patch-game-code
description: Reads the compiled code of the user's own copy of the game (functions, variables, who calls or uses what) and makes, tests and records small patches to the converted copy. Use it to find out how the game decides something (picture size, frame rate, menus, saves, quitting), to change a fixed number or skip a step inside the game, when a --patch-function stops the build after a game update, and whenever otool, nm, disassembly or a function name of the game comes up.
---

# Read and patch the game's code

There's no source code, but the program still has its function names, so its code can be read by name. A patch replaces a few instructions in the converted copy; the Steam copy is never touched.

Check first that a patch is needed. If a system call could give the game a different answer, a shim is better (`diagnose-game` skill): it survives game updates.

`G=.claude/skills/patch-game-code/scripts/gamecode.sh` below. The first use takes some seconds, later ones are quick. Its working files are in `~/Library/Caches/mina-ios/gamecode`, outside the project.

## Reading

```sh
$G find 'Camera::Update'          # what exists
$G fn 'HUDCamera::Update()' 120   # one function, first 120 lines
$G uses s_screenHeight            # who reads or writes a variable
$G calls 'ycRenderWindow::InitSwapChain'
```

- Start from a word the user sees. Menu entries, log messages and options are often function or variable names. Follow `uses` and `calls` from there.
- Search for a number in every form: decimal, hex, as a float (`0x43100000` is 144.0), as a shift (`lsl #8` is times 256), and as a multiplication that replaces a division (`umull` or `mul` by a large odd number, then a shift).
- One number can sit in several places. The picture height needed four functions, and changing only the first two gave a squashed picture or no change.
- What the compiler knew, it left out. An offset that is always 0 isn't added anywhere, so storing another value there does nothing until the sum is patched too.
- Function names tell you more than comments could. Read the callers before you guess what a value means.

## Changing

1. Write down in one sentence what the function does now and what it should do.
2. Get the digits for the new instructions with `$G asm '...'`, and with `$G adrp` for page addresses, which depend on where they are placed. A patch has as many instructions as it replaces; fill up with `nop` (`d503201f`).
3. Only use registers that nobody reads afterwards, and check that no jump leads into the middle of what you replace.
4. If a value should be adjustable, make the game read a variable instead of another fixed number. A shim can then set it while the game runs.
5. **`$G try '_symbol=OLD:NEW'`** applies it to a scratch copy and shows before and after. OLD has to occur exactly once in the function, so take enough neighbouring instructions. Read the "after" lines as the processor would.
6. Add it where the others are: `scripts/run.sh` for a single one, `scripts/lib.sh` for a group. Name it, and say in a comment what the game does and what the patch changes. Keep the variables `leak`, `notice` and `CONVERT_ARGS` on lines of their own in `run.sh`, because `scripts/pack.sh` reads them from there.
7. Test on the phone (`test-on-iphone` skill). Then run `scripts/pack.sh`, which fails unless the script for other people makes the same app.

## Limits

- Never remove, fake or work around a Steam ownership or DRM check. "Steam Not Found" was only skipped after the code showed that it's a notice: the game had already gone on with local saves, and it's still told that Steam is missing.
- What `gamecode.sh` prints is the game's code. Don't put it into the project, notes, commits or uploads. Describe it in words and name the function.
- The one exception is the patch list itself. `CLAUDE.md` states its size (110 bytes in 10 places). If your patches change that, tell the user the new numbers and ask before changing the rule.

## When a game update stops the build

That's the check doing its job. Compare the function in the new version with the old one (each version has its own folder in the working files), and decide again whether the patch is still needed and right. Don't just adjust the digits. The script for others is tied to one Steam build too, so it needs new checksums and a new `scripts/pack.sh`.
