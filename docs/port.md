# What this port changes

A summary for players: what's different from the Mac version, what you gain, and what you give up. The technical details are in [known-gaps.md](known-gaps.md).

"Tried" means seen on one iPhone Duo with iOS 27.3, the only device so far.

## In short

The Mac version's own program runs on the iPhone. It isn't rewritten, emulated or streamed. That works because a modern Mac and an iPhone use the same kind of processor and the same graphics system.

- **Around the game,** 12 small libraries of ours answer the questions the game would normally ask a Mac.
- **In the game's program,** only 28 instructions in 11 places are different: one place for a memory leak, one for a message, nine for a taller picture.
- **While it runs,** our libraries also set a few of the game's own values, such as the picture height, and take over one line in the video menu.

Your Steam copy is never changed. All of this happens in the new app.

## Everything that changed

| | Mac version | This port |
|---|---|---|
| **Picture** | 16:9, so an iPhone Duo or iPad shows black bars | Shows more rows of the world, as many as fit. On the open Duo it fills the screen: 180 rows instead of 144 |
| **Status bar** | On a black strip | On top of the world, dark only behind its parts, and clear of the screen's round corners |
| **Small rooms** | Fill the space above the status bar | Centered, with the world around them |
| **Filters** | None | Optional CRT, HD and LCD looks, switched in the video menu |
| **Frame rate** | The game's Max FPS setting | The same setting. iOS is asked for 120 Hz while it's above 60 |
| **Touch** | None | Stick and buttons on the screen while no controller is connected |
| **Controllers** | Read directly from the hardware, which iOS doesn't allow | Passed on through iOS, with the right button prompts |
| **Sound** | Mac audio | The same sound, also with the silent switch on |
| **Saves** | Synced by the Steam program | Synced by our own Steam Cloud code, because there is no Steam program on iOS |
| **Older saves** | One backup: the save before the current one | Also dated copies, with a list to go back to one |
| **Leaving the app** | Not an issue on a Mac | The game pauses at once, and nothing is drawn in the background |
| **Memory** | Some graphics memory is never given back | Both leaks we found are fixed |
| **"Steam Not Found"** | Shown when Steam isn't running | Skipped. The game still knows that Steam is missing, and saves locally as it does on a Mac |
| **Window border setting** | Switches the border | Replaced by the filter setting, as there's no window |
| **Internet** | Allowed | Web requests through iOS are blocked, except ours to Steam |

![The Filter line in the game's video options, with CRT on](images/filter-menu.jpg)

The filters up close, at the phone's real pixel size:

![Close-up of the picture without a filter, and with CRT, HD and LCD](images/filters-closeup.jpg)

- **CRT**: glowing lines with fine color stripes and a soft glow, like an old TV
- **HD**: smooths round and slanted shapes and keeps most straight edges
- **LCD**: a fine pixel grid, like an old handheld

## Benefits

- **Full speed.** The program runs as it is, at a steady 60 or 120 fps.
- **More of the world on the screen** on squarer devices, instead of black bars.
- **Your save travels.** With Steam Cloud, the phone and a computer can share one save.
- **You can go back.** The app keeps older copies of your save, with or without Steam.
- **Play without a controller,** or with one and the right prompts.
- **No jailbreak and no tricks with iOS's security.** It's an ordinary app, signed by you.
- **No Mac needed.** The app can also be made on Windows.
- **Your copy stays yours.** The project has no game files, and your Steam sign-in stays on the device.

## Drawbacks

**Before you start**

- You have to sign it yourself. With a free Apple ID, you install it again every seven days.
- It fits one version of the game: Steam build 24161969. After an update of the game you stay on that build until this project catches up. The GOG version isn't supported.
- The app is about 860 MB and needs about 1.5 GB of memory. Older devices may not manage that.
- Only one device has been tried.

**While you play**

- **No Steam features apart from cloud saves:** no achievements, no overlay, no play time.
- **No rumble.** Only an 8BitDo controller has been tried. PlayStation and Switch Pro controllers should work, but nobody has checked. Neither has anyone tried a keyboard.
- **The touch buttons** have only been tested with automated presses, not by playing a whole session with thumbs.
- **You see more than the designers planned.** Most of what we checked looks right, but we haven't seen every boss room, conversation and map. Around a small room you see parts of the rooms next to it, or black where there is nothing.
- **Long iPhones keep bars at the left and right,** because the picture isn't wider than on a Mac. On an iPhone 16 it would cover about 81% of the screen. That is calculated, not tried.
- **HD filter:** some slanted shapes look odd, such as the slash in the zeros of the status bar.
- **Long sessions:** the longest one measured took six minutes, with steady memory and no heating. An hour hasn't been measured.

**In general**

- It's unofficial. An update of iOS or of the game can break it, and Yacht Club Games can't help you with it.
- [Steam's agreement](https://store.steampowered.com/subscriber_agreement/) (section 2G) says that you may not change or reverse engineer a game, except where the law allows it. This port changes your copy, as mods do. Whether you do that with your account is your decision.
- You can't share the finished app, because it contains the game.

## Going back to an older save

The app copies your save when the game starts, every few minutes while you play, and when you leave or quit. It keeps:

- the last 10 copies, at least five minutes apart
- the last copy of each of the last 7 days you played

To go back, close the game, hold its icon and choose **Restore a Save**. Pick one by its date and play time. The save you had until then stays in the list, so you can change your mind. If you use Steam Cloud, the restored save is sent there too.

The copies are inside the app, so deleting the app deletes them. They don't show up in the Files app.

## Steam Cloud saves

Signing in is optional. Without it, your save stays on the device.

**When it syncs**

- Before the game reads your save, at every start
- Every two minutes while you play, if the save changed
- When you leave or quit the game

**What it does**

- The side that changed since the last sync wins. If both changed, it asks you.
- The first upload to an empty Steam Cloud asks too, and lists the files.
- It never deletes a save. Whatever it replaces goes to a backup folder inside the app.
- It stops if something looks unfamiliar, damaged or half-written.
- Your button settings aren't synced, so a computer's don't end up on the phone.

**What you should know**

- **The sign-in.** Your password is encrypted with Steam's key, sent only to Steam and never saved. The app keeps a sign-in token in the device's keychain. A token like that is worth protecting like the password itself, so only install an app that you made yourself.
- **It isn't an official Steam feature for apps.** Valve could change something and break it.
- **What has been tried:** first upload, uploads while playing, on leaving, and on quitting, and a save moving between the phone and a PC. Keep a copy of a save you care about before the first try.
- **The backups inside the app** don't show up in the Files app. Getting at them takes a Mac with Xcode.

## Measurements

On an iPhone Duo with iOS 27.3.1:

| | |
|---|---|
| Frame rate | 60 fps steady; 117 to 121 with Max FPS at 120 |
| Memory | 1.4 to 1.5 GB during play, not growing in six minutes. Without the fixes it grew by about 1 MB a second |
| From button press to picture | 74 ms at 60 fps, 35 ms at 120 fps, middle of 30 presses in the menu. A Bluetooth controller adds its own delay |
| Graphics chip, per picture | 1.2 to 1.3 ms without a filter, 2.2 to 2.8 ms with one. At 120 fps there are 8.3 ms |
| Heat | "Nominal", iOS's lowest level, in every measurement |

If you want faster answers from the game, set Max FPS to 120. That made the biggest difference of everything we tried.
