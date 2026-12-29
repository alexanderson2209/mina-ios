# How this app was made

On 25 and 26 December 2026, the Mac version of Mina the Hollower was made to run on an iPhone Duo without its source code. This is how that went, wrong turns included. It's for developers and AI agents who want to understand the project, continue it, or try the same with another game.

Two parties did the work. **The user** owns the game and the phone, made the decisions, and tested by hand, eye and ear. **Claude** (Claude Code with Opus 5.6) read the code, wrote the changes and ran the tests. "We" means both.

This file tells the story. For exact facts, use [known-gaps.md](known-gaps.md) (every problem and its fix) and [plan.md](plan.md) (the dated log). If they disagree with this file, trust them.

## The short version

- The game runs at 60 or 120 fps with picture, sound, controllers, touch controls, saves and Steam Cloud. It fills the Duo's open screen and has optional CRT, HD and LCD filters.
- Nothing was recompiled or emulated. The Mac program already contains the kind of code an iPhone runs. It was relabelled for iOS, and the Mac-only system libraries it asks for were replaced with small libraries of our own, called **shims**.
- Ten short patches change the game's own program: one fixes a memory leak, one skips a message, eight make the picture taller.
- A Python script lets other owners make the app from their own copy on Windows or a Mac. It contains no game files.
- The first launch was easy compared with what followed. Most of the time went into timing bugs, memory, the controller and signing in to Steam.

## Where it started

Before the first session there was a folder with research notes, a few scripts and a list of predicted failures. Nothing had been run.

The game was a good candidate for four reasons:

- Its code is arm64, the same as an iPhone's.
- It draws with Metal, which iOS has too.
- It has no JIT, meaning it doesn't generate code while running. iOS doesn't allow that for ordinary apps.
- Its function names were still in the program (37,176 symbols), so its code could be read by name.

One thing made it harder. SDL2, the library that handles its window, sound and input, is built into the program. A separate SDL2 could have been swapped for the iOS version. Here, everything SDL2 expects from a Mac had to be answered instead.

We didn't start from zero. The converter is [macos-on-ios](https://github.com/zorrobyte/macos-on-ios-public), which had already run Cyberpunk 2077 on an iPad. The audio fix and the Steam connection are adapted from [hades2-ios](https://github.com/Neeeser/hades2-ios). [PortMaster](https://github.com/PortsMaster/PortMaster-New/tree/main/ports/mina) had already found the game's memory leak.

## Timeline

Hours and minutes since the first message. This includes time spent waiting for each other, but not the research done beforehand.

| Time | What happened |
|---|---|
| 0:00 | Checks, setup, reading the game's code |
| 0:29 | Startup fixes work with a stand-in app in the simulator |
| 0:31 | The converter's own test app runs on the iPhone |
| 0:40 | The game runs at 60 fps, after one crash and two hangs |
| 0:50 | The memory leak at the title screen is fixed |
| 1:17 | The controller works |
| 1:27 | The user confirms sound, saves, folding and app switching |
| 1:33 | The memory growth when folding is fixed |
| 1:36 | The user sends a list of five features |
| 2:06 | Button prompts, touch controls and the full Duo screen are done |
| 2:30 | Steam Cloud works against a made-up Steam |
| 2:53 | First real upload to Steam Cloud |
| 3:27 | The game runs from an app's own storage, a step towards a downloadable app |
| 3:56 | Change of plan: a script instead of converting on the phone |
| 4:25 | The script downloads the game from Steam and makes the app |
| 4:34 | That app, signed with Feather, plays on the iPhone |
| 4:52 | The same script works on Windows 11 |

## The story

### 1. Reading before running

The first half hour changed nothing on the phone. We compared the system calls made by the SDL2 inside the game with what the converter's shims offered. That turned up two startup crashes that the research had missed, and showed that controllers couldn't work at all: the game was built without Apple's controller support, and iOS blocks the other methods it uses.

Then came the most useful shortcut of the project. We built a tiny Mac app on the same SDL2, set up to make the same startup, window, sound and event calls as the game, and ran it through the converter in the iPhone Duo simulator. It exposed two more startup crashes within minutes, without an 837 MB install each time. That app was a throwaway and isn't in this repository.

Before the game, we put the converter's own test app on the phone. When it worked, we knew that signing and installing weren't the problem.

### 2. One crash and two hangs

The first launch crashed while loading. The next two showed nothing at all: 0 fps and almost no processor use. Both were timing bugs in the converter that only the real game triggered.

- **The crash.** The converter intercepts file checks. One of them asked iOS for the app's folder while iOS was already holding a lock for that same question. The fix is to ask once, before the interception starts.
- **The hang.** Mac games like this one run their own loop and never hand control to the system, so the converter starts the iOS side on a separate stack and switches between the two. The game made its window through the main queue at the exact moment of a switch, and each side waited for the other.

The debugger crashed when we attached it to the phone. Something simpler worked: make the game abort, and iOS writes a crash report with the stack of every thread. That showed who was waiting for whom.

After both fixes, six launches out of six reached 60 fps. The biggest unknown also went well: iOS accepted all the Mac shaders loaded so far, after the converter changed one flag in them.

### 3. A fix that did nothing

Memory grew by about 1 MB a second, which would have ended the game after roughly 35 minutes. PortMaster had a known fix of one instruction. We applied it, and nothing changed.

The reason was a second bug, in the converter, which held on to the same graphics buffers. Either bug alone was enough to keep them all. We measured each combination:

| Build | Growth |
|---|---|
| Neither fix | 0.98 MB/s |
| Game fix only | 0.96 MB/s |
| Converter fix only | 0.99 MB/s |
| Both | none in 62 seconds |

After the second row, it would have been easy to decide that the known fix was wrong and throw it away.

Folding the phone or switching apps cost another 100 MB each time. That was the game's own bug: it makes a new drawing surface for every size change and never removes the old one. We wrote a self-test that shrinks and restores the game four times. It went from 1,408 to 1,807 MB without the fix, and back to 1,407 MB after every cycle with it.

### 4. The controller, and three wrong theories

The controller connected, but no press reached the game. This took about 26 minutes and several wrong ideas:

1. **The wrong kind of main screen.** Apple recommends a special one for games. We switched, and nothing changed.
2. **The controller is in the wrong mode.** The user tried it in another game on the same phone, where it worked. That one test ruled out the controller and pointed at the converter.
3. **Our own code starts too early.** We made it wait. That wasn't enough either.

What settled it was a trace of the system methods involved. It showed iOS receiving every press, passing it up to the app and dropping it there, because the controller system had never registered with the app. SDL2 triggered that registration before the converter had started the iOS side, so there was no app to register with. Starting the iOS side a little earlier fixed it.

The user also spotted a flaw in the testing. A log without presses proves nothing if nobody was pressing. From then on, a test ended with a tap on the screen, which we knew worked. If the tap was in the log and the presses weren't, the result was real.

### 5. Moving a working fix to a better place

Presses first reached the game as keyboard keys. That worked, but the game then showed keyboard prompts. Instead of patching the prompts, we removed the cause: the shim now pretends that a real controller is plugged in at the level where the Mac's SDL2 looks for one. The game chose the right prompts by itself, and the touch controls could use the same pretend controller.

At first the game ignored it. SDL2's own source had the answer. On a Mac, it takes an Xbox 360 controller with version 0 for Steam's virtual one and skips it. We had reported version 0; real ones report 1.14.

**Filling the Duo's screen** took several attempts. The game draws 144 rows and scales them up. Changing that number where it's first set gave a squashed picture, and changing the second place didn't help. The real sums were in two other functions. The status bar then refused to move, because the compiler had known its offset was always zero and had left it out of the calculation. One more patch put it back. The game then drew 180 rows, so you saw more of each room.

A fixed number suits one screen only, so the game now reads the number of rows from memory and a shim sets it for each screen. Then the user couldn't see the last zero of the status bar: the screen's round corner covered it. Our screenshots had never shown that, because they are always square. iOS knows how round the corners are, so the shim asks and keeps the status bar clear of them. A day later, pictures taken while the user played showed that rooms smaller than the new view slid up and down with Mina. The game's camera had never met such a room, so its limits now have a rule for it: center it. In the end the world got the whole screen, and the status bar moved on top of it. Without its black bar the numbers got lost in front of trees, so the bar stayed, but see-through.

**The icon** was blank because the converter dropped the Mac one. It's now made from the owner's copy on every build, so the artwork never enters this repository.

### 6. Steam Cloud meets a real person

The only save in existence was on this phone, so this part got the most care. We compared how other iOS projects handle it, then wrote the rules: never delete a save, back up whatever gets replaced, ask when both sides changed, and stop if anything looks unfamiliar. We tested first upload, conflict, download, offline and expired sign-in against a made-up Steam before a real account was involved.

Then the user tried it, and found three things those tests had missed:

- **Signing in.** We had offered a link that opens the Steam app on the same phone. Steam refuses that and wants its camera to scan the code. This is a security rule, so we left it alone and added account name and password with approval in the Steam app.
- **Quitting.** Our upload ran at a normal exit. The game leaves with `_Exit`, which skips that step, so the user's first quit uploaded nothing. The save was still safe on the phone. The upload now runs first.
- **AutoFill.** The user had to fill in name and password separately. iOS has two ways to do this, and only one fills in both. The screen now points to that one.

**The "Steam Not Found" message** at every start was removed at the user's request, after checking what it was. The code showed that the game had already switched to local saves, and that closing the message led to the same place as never showing it. It's a notice, not an ownership check. The game is still told that Steam is missing.

### 7. An app for other people

The user wanted others to be able to download an app, sign in to Steam and play. The game can't be included, so the app would have to convert it on the phone. That depended on one question: does iOS run program code that an app writes itself?

We tested it before building anything around it. The answer is yes, if the code is signed with the same certificate as the app. Unsigned code is refused, and changing one byte of a signed file gets the app closed. The real game ran that way from a 1.6 MB app.

But converting changes the program, so it must be signed again afterwards, on each person's phone, with that person's private key. We wrote the converter and the signing for the phone and tested them on the Mac. Then the user asked whether a script that makes the app on a computer would be simpler. It was:

| | Convert on the phone | Script on a computer |
|---|---|---|
| Needs your private key | Yes, handed to our app | No, your signing tool keeps it |
| Still to build | Signing on a real phone, the whole download | Little |
| What people put up with | Giving our app their certificate | Needing a computer, again after each game update |

The phone version is kept in [converter/on-phone](../converter/on-phone), unfinished.

The next question was whether the script could run on Windows and Linux. Almost nothing turned out to need a Mac. Only our own libraries do, and those can be built once and shipped. The Mac converter now writes down every change it makes as a **recipe**, and a plain Python script repeats it. To be sure both do the same, `scripts/pack.sh` compares their results every time it makes the download.

Two findings came from watching what the Steam download tool, DepotDownloader, really does. It saves the Steam sign-in on the computer without being asked, so our script removes the one it adds. It also seems to create files at full size before filling them, so an interrupted download can look complete. The script only trusts a download that finished, and checks every file.

### 8. Getting ready to share

The project's first rule was not to share anything. The user changed it: our own work may be shared; the game, secrets and personal details never. Before anything was uploaded, we searched the files for what the new rule forbids. That found a missing license text and one developer team ID, both fixed.

The last test ran on the user's Windows PC, with a second Claude session there following written instructions. It took 87 seconds, but the fingerprint of the result didn't match the Mac's. The difference was four icon files: identical pixels, compressed by a different version of the same library. Expecting identical files was the mistake, not the app.

### 9. The second day

With the game playable, the rest was comfort.

**Pausing and 120 fps.** The game now stops drawing when you leave it. iOS keeps the screen at 60 Hz unless an app asks for more, so a shim now asks when the game's own Max FPS setting is higher.

**Input lag.** The user wanted to know how long a press takes to show. We pressed buttons at random moments and timed the first picture that changed: 74 ms at 60 fps, 35 ms at 120. Letting fewer pictures wait for the screen sounded like an easy gain, but it halved the frame rate and made the lag worse. Then 90 real presses suggested that the user's Bluetooth controller only reports about 27 times a second, which costs more than anything left to gain in the game.

**Filters.** The user asked for three looks they knew from mods by BonusJZ. We wrote our own, as a last step between the game's picture and the screen. They needed a switch inside the game, and the video menu had a line for the window's border, which means nothing on a phone. A shim took it over without another patch.

One bug remained. The chosen filter was sometimes forgotten when the game was closed right after choosing. The first explanation, that iOS stores settings a little later, led to a one-line fix that didn't work. A test that closed the game one second after each choice showed that. The choice now has a small file of its own, which passed the same test.

## What we learned

1. **Test the riskiest assumption first, as cheaply as possible.** The stand-in app and the "does iOS run this?" test each took minutes and decided what to build.
2. **A fix that changes nothing may still be right.** Something else can cause the same symptom. Measure every combination before discarding it.
3. **Make "no result" mean something.** End a test with an event you know will be logged.
4. **Look at where the data stops, not where you expect it to.** The trace found in one run what three theories had missed.
5. **Ask for the one test that splits the problem in half.** Trying the controller in another game took the user a minute.
6. **Fix the cause at the right level.** One pretend controller replaced a key mapping, fixed the prompts and carried the touch controls.
7. **Tests only cover what you thought of.** Everything around Steam Cloud passed, and a real person still found three problems.
8. **Compare results, not just "it runs".** Comparing the script's app with the converter's, file by file, is why it can be trusted.
9. **Be willing to set finished work aside.** The script replaced code that worked, because it asked less of the people using it.

## How the work was organised

- **Notes as memory.** The session was too long for the AI to hold at once, and its context was condensed nine times. `plan.md` and `known-gaps.md` carried the facts across, so each finding was written down when it was made.
- **Honest labels.** Facts are marked Seen, Predicted or Unknown. Nothing counts as fixed until it has been seen on the device. Several predictions were wrong and are corrected in the notes.
- **One change, then the log.** `scripts/run.sh` converts, installs, launches and saves the log. A line every second shows frame rate, memory and input, which answered most questions.
- **Testing without hands.** Scripted button presses, screenshots taken over the cable and the simulator covered a lot. Sound, feel and real accounts needed the user.
- **Backups first.** The save was copied before installs that could affect it. When testing added 37 seconds to it, the copy went back.
- **The user decided** what to install, sign in to, download, upload and publish. Passwords were typed only on the phone.
- **Patches that refuse to guess.** Each one names a function and the exact instructions it expects there. If a game update changes them, the build stops.

## Trying this with another game

This is advice from one game, not a tested recipe.

1. **Check that it can work.** You need arm64 code, Metal, no JIT, and a copy that runs without its store client. Stop at an ownership check; don't work around it.
2. **Find out what's inside.** Which libraries are built in, and which are separate? Are function names still there? `scripts/inspect.sh` shows the kind of report to aim for.
3. **Read other ports first.** They document failures you'd otherwise meet yourself. Check the license before reusing code.
4. **List the failures you expect,** in the order they should appear, and correct the list as you go.
5. **Go in steps:** a stand-in app in the simulator, a test app on the device, then the game. Then picture, sound, input, saves and memory.
6. **Measure memory early,** at idle, during play and after size changes.
7. **Leave the comfortable things for last.** They're easier once everything underneath is stable.

## Where things are

| Path | What it is |
|---|---|
| [converter/shim/overrides](../converter/shim/overrides) | The shims. `AppKit.m` is the heart: window, events and the two stacks |
| [IOKit_Controller.m](../converter/shim/overrides/IOKit_Controller.m) | The pretend controller |
| [AppKit_SteamCloudCore.m](../converter/shim/overrides/AppKit_SteamCloudCore.m) | Steam Cloud: the rules and the connection |
| [convert_app.py](../converter/tools/convert_app.py) | The converter, on a Mac |
| [macho.py](../converter/tools/macho.py) | The same changes to program files in plain Python |
| [scripts/run.sh](../scripts/run.sh), [lib.sh](../scripts/lib.sh) | Build, install and launch; the eleven patches, explained |
| [AppKit_Filters.m](../converter/shim/overrides/AppKit_Filters.m) | The filters' switch in the game's menu; the looks are in `AppKit_FilterShaders.m` |
| [ipa](../ipa) | The script for other people, its guide and its tests |
| [CLAUDE.md](../CLAUDE.md) | The project's rules. AI agents should read this first |

## What isn't proven

- Any device other than one iPhone Duo (iPhone19,4, iOS 27.3.1)
- An hour of play in one go. The longest stretch measured was six minutes
- Touch controls with real thumbs
- Every boss room, conversation and map with the taller picture
- Bringing a save from Steam Cloud to a computer
- The script on Linux, and signing tools other than Feather
- Any game version other than Steam build 24161969. The script refuses others, including GOG's

## Credits and limits

This stands on other people's work. The converter is macos-on-ios by Ross Fisher, and parts of the audio and Steam code are adapted from hades2-ios by pythontyphon, both under the MIT license. The checks around an upload follow Tolkara (MIT), and the HD filter uses ideas from Hyllian's xBR. The full-screen world behind the status bar and the centered small rooms were ideas from TLin-Y's Any Aspect Ratio mod, and the three filters from BonusJZ's mods. The code for both is ours. PortMaster and mina-recomp supplied facts about the game, but no code. [sources.md](sources.md) lists the versions used at the start.

The project is unofficial and has no connection to Yacht Club Games, Valve or Apple. It contains no game files, and everyone needs their own copy of the game. A finished app contains that copy, so it must not be shared.
