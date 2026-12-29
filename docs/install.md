# Install the game on your iPhone or iPad

You make the app yourself, from your own copy of the game. This guide has a part for each system:

- [Windows](#windows)
- [Mac](#mac)
- [Linux](#linux)

On our Windows 11 PC, the script needed a minute and a half, with the download from Steam. To change the project or build everything from source, see [build.md](build.md) instead.

## How it works

1. You download a small zip (about 250 KB). It has a script and our libraries, but no part of the game.
2. The script takes the Mac version of the game and turns it into an iPhone app. On Windows and Linux it first downloads that version from Steam, with your account.
3. The app is signed with your own Apple ID and installed. iOS doesn't run unsigned apps.

No jailbreak is needed, and nothing has to stay running on the computer.

## What you need

- **The game on Steam**, on your account. The GOG version isn't supported: the script refuses it.
- **An iPhone or iPad with iOS 17 or later.** So far only an iPhone Duo with iOS 27.3 has been tried. The game uses about 1.5 GB of memory, so iOS may close it on older devices.
- **A computer** with about 2.5 GB of free space and [Python](https://www.python.org/downloads/) 3.9 or later.
- **An Apple ID.** A free one and a paid developer account differ a lot:

| | Free Apple ID | Paid developer account |
|---|---|---|
| Costs | nothing | a yearly fee to Apple |
| The app opens for | 7 days, then you install it again | about a year |
| [Apple's limits](https://developer.apple.com/support/compare-memberships) | 3 apps of this kind on a device, 10 app IDs at a time | far higher |
| Tried with this game | no | yes |

### What has been tried

| | Making the app | Installing it |
|---|---|---|
| Mac | works | works, with Xcode or with Feather |
| Windows 11 | works | not tried from Windows |
| Linux | **not tried yet** | not tried |

If you try something from this list that nobody has, please open an issue and say how it went.

## Windows

1. Install Python from [python.org](https://www.python.org/downloads/).
2. Download `mina-ipa.zip` from the [latest release](https://github.com/alexanderson2209/mina-ios/releases/latest).
3. Right-click the zip and choose **Extract All**. Don't run the script from inside the zip.
4. Open the new `mina-ipa` folder, right-click an empty spot and choose **Open in Terminal**.
5. Run:

   ```powershell
   py make_ipa.py
   ```

6. [Get the game from Steam](#getting-the-game-from-steam), as the script explains.
7. When it says **Done**, there is a file `Mina.ipa` in the folder. Continue with [Sign and install](#sign-and-install).

If Windows doesn't know `py`, try `python make_ipa.py`.

The Windows version of the game that Steam may have installed can't be converted. That's why the script downloads the Mac version.

## Mac

1. Download `mina-ipa.zip` from the [latest release](https://github.com/alexanderson2209/mina-ios/releases/latest) and open it to unpack it.
2. Open Terminal, type `cd` and a space, drag the `mina-ipa` folder into the window, and press Return.
3. Follow A if you have Xcode, or B if you don't.

The script uses the game that Steam installed on this Mac. If it isn't there, it [gets the game from Steam](#getting-the-game-from-steam).

### A. With Xcode: the script does everything

1. In Xcode, open **Settings > Accounts** and sign in with your Apple ID. Only a paid developer account has been tried here.
2. Connect the device with a cable, unlock it and tap **Trust**.
3. On the device, turn on **Settings > Privacy & Security > Developer Mode**. It restarts. If the switch isn't there, open Xcode while the device is connected and look again.
4. Run:

   ```sh
   python3 make_ipa.py --install
   ```

If you have more than one device or developer team, it asks which one to use. That's all; go on to [First start](#first-start).

### B. Without Xcode

1. Run:

   ```sh
   python3 make_ipa.py --ipa
   ```

   If your Mac offers to install the command line developer tools, accept, or install Python from [python.org](https://www.python.org/downloads/).
2. When it says **Done**, there is a file `Mina.ipa` in the folder. Continue with [Sign and install](#sign-and-install).

## Linux

**Nobody has run this on Linux yet.** The script avoids everything that only exists on Windows or a Mac, and its download tool has versions for x64 and ARM64. So it should work, but you may be the first to find a problem.

1. Check that `python3 --version` says 3.9 or later.
2. Download `mina-ipa.zip` from the [latest release](https://github.com/alexanderson2209/mina-ios/releases/latest), then:

   ```sh
   unzip mina-ipa.zip
   cd mina-ipa
   python3 make_ipa.py
   ```

3. [Get the game from Steam](#getting-the-game-from-steam), as the script explains.
4. When it says **Done**, there is a file `Mina.ipa` in the folder. Continue with [Sign and install](#sign-and-install).

The Linux or Proton version of the game can't be converted. That's why the script downloads the Mac version.

## Getting the game from Steam

Only needed if the script doesn't find the Mac version on your computer.

1. The script asks to download [DepotDownloader](https://github.com/SteamRE/DepotDownloader) (about 33 MB), a free program by SteamRE. Type `y`.
2. A code appears. In the Steam app on your phone, open **Steam Guard**, scan the code and approve the sign-in.
3. The download is 777 MB. If it stops, run the script again and it carries on.

- **The code doesn't fit in the window?** Make the window larger and run the script again.
- **No Steam app at hand?** Add `--account YOUR_ACCOUNT_NAME`. DepotDownloader then asks for your password.

Our script never sees your password. DepotDownloader saves the sign-in on the computer, and the script removes it afterwards.

## Sign and install

For `Mina.ipa`. You need a tool that signs the app with your Apple ID and installs it. These are made by other people:

| Tool | Runs on | Apple ID | Tried with this game |
|---|---|---|---|
| [iloader](https://github.com/nab138/iloader) | Windows, Linux, Mac | free or paid | no |
| [Sideloadly](https://sideloadly.io) | Windows, Mac | free or paid | no |
| [Feather](https://github.com/claration/Feather) | the iPhone or iPad itself | needs a developer certificate | **yes, works** |

### iloader or Sideloadly

1. Install the tool, and what its own guide asks for:
   - **Windows:** iTunes. Sideloadly's help says to use the version from Apple's website, not the one from the Microsoft Store. iloader's guide links to the one it wants.
   - **Linux:** `usbmuxd`, from your package manager if it isn't there already.
2. Connect the device with a cable, unlock it and tap **Trust**.
3. Sign in to the tool with your Apple ID, choose `Mina.ipa` and install it.
4. On the device, turn on **Settings > Privacy & Security > Developer Mode**. It restarts. The switch may only appear after the app is installed.
5. If iOS says **Untrusted Developer**, open **Settings > General > VPN & Device Management** and trust your Apple ID.

### Feather

1. Bring `Mina.ipa` to the device, for example with AirDrop or through the Files app. Have about 4 GB free there, because several copies of the app exist for a while.
2. Import it in Feather, sign it and install it.
3. Leave the signing options as they are. Above all, leave **Liquid Glass** support off, because it changes the game's program.
4. Turn on Developer Mode, as above.

Write down the app ID that Feather shows. You need the same one for updates.

## First start

- **Steam Cloud.** The app offers to keep your save in Steam Cloud. Signing in is optional.
  - *If the Steam app is on the same device:* use your account name and password, then approve the sign-in in the Steam app. To fill in both at once, tap **Passwords** above the keyboard.
  - *If it's on another device:* scan the code with it.
  - *Later:* close the game, hold its icon and choose **Steam Cloud**. You sign out there too.
- **Older saves.** The app keeps copies of your save. To go back to one, close the game, hold its icon and choose **Restore a Save**.
- **Controls.** Connect a Bluetooth controller, or play with the touch buttons. They disappear while a controller is connected.
- **120 fps.** In the game: **Options > Video > Max FPS**. It also makes the game answer faster.
- **Picture filters.** In the game: **Options > Video > Filter**, then left, right or A.

[port.md](port.md) explains how the saves are handled, and what's better and worse than on a computer.

## Updates

The app never updates itself, neither when Steam updates the game nor when this project does.

1. Download the newest `mina-ipa.zip` and make the app again.
2. Install it over the old one, **without deleting the old one first**. Use the same tool, the same Apple ID and the same app ID.

Then your save stays. With another app ID you get a second app with a save of its own.

With a free Apple ID you do step 2 every seven days. Keep `Mina.ipa` for that, so you don't have to make it again.

## If something goes wrong

| What you see | What to do |
|---|---|
| "is a different version from the one this was made for" | Your installed game is newer or older than build 24161969. Run the script with `--download` to get that build from Steam, or look for a newer release |
| "The game wasn't downloaded" | The reason is in the lines above it. The Steam account has to own the game. Run it again to carry on |
| "The Mac version of Mina the Hollower isn't in" | You gave it the Windows or Linux version. Run it without a folder |
| "didn't come out as expected" | Please open an issue with the text. It contains your system and Python version |
| "Xcode couldn't get permission from Apple" | Sign in again in Xcode, under **Settings > Accounts** |
| The app is installed but won't open | Turn on Developer Mode, and trust your Apple ID as described above. With a free Apple ID, seven days may have passed: install it again |
| "maximum number of installed apps" or "maximum App ID limit" | These are Apple's limits for free Apple IDs. Remove another app you installed this way, or wait a week |
| It closes by itself after a while | Probably memory. Close other apps, and please open an issue with your device and iOS version |
| Only 60 fps | Set **Options > Video > Max FPS** to 120. The device needs a 120 Hz screen, and Low Power Mode limits it to 60 |
| Two copies of the game on the device | They have different app IDs. Before you delete one, make sure that your save is in the other or in Steam Cloud |

When you open an issue, never attach `Mina.ipa`, game files or your save.

## Remove it

Deleting the app deletes its save and all older copies too. If you use Steam Cloud, open the app once more so that it uploads. Then sign out by holding the icon and choosing **Steam Cloud**, because iOS can keep a saved sign-in after an app is deleted.

On the computer, delete the `mina-ipa` folder. It holds the downloaded game and DepotDownloader.
