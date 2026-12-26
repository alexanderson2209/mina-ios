Mina the Hollower on iPhone and iPad
====================================

This makes an app for your iPhone or iPad out of your own copy of Mina the Hollower. It can do two things:

  - make Mina.ipa, an unsigned app that you install with a tool of your choice (Windows, Linux, Mac)
  - sign the app and install it on your iPhone or iPad right away (Mac with Xcode only)

It isn't made or supported by Yacht Club Games, Valve or Apple. The download has no game files in it. The full guide, with
every step for Windows, Mac and Linux and what to do when something fails, is at

  https://github.com/alexanderson2209/mina-ios/blob/main/docs/install.md

You need:

  - Mina the Hollower on Steam (the GOG version isn't supported)
  - a computer with Windows, Linux or macOS, about 2.5 GB of free space, and Python 3.9 or later (python.org)
  - an iPhone or iPad with iOS 17 or later. So far only an iPhone Duo with iOS 27 has been tried. The game needs about
    1.5 GB of memory, so older devices may close it


1. Start

  Unpack this folder, open a terminal in it and run

    Windows:       py make_ipa.py
    Linux, Mac:    python3 make_ipa.py

  On a Mac with Xcode it asks which of the two you want. To skip the question, add --ipa or --install.

  The script needs the Mac version of the game, also on Windows and Linux. On a Mac it uses the copy you have
  installed. Otherwise it offers to download it from your Steam account with DepotDownloader, a separate free program.
  You sign in there by scanning a code with the Steam app. The script never sees your password, and afterwards it
  removes the sign-in that DepotDownloader saves on the computer.


2a. With --install, on a Mac with Xcode

  Sign in to Xcode with your Apple ID first (Settings, Accounts), connect the device with a cable, unlock it, and turn on
  Developer Mode: Settings, Privacy & Security, Developer Mode. The script signs the app with your own certificate and
  installs it. If there is more than one device or developer team, it asks. That's all.

  Run it again to update the app; your save stays. It gets an id of its own, so it doesn't replace another copy of the
  game. To choose the id yourself, add --bundle-id.


2b. With --ipa

  At the end there is a file called Mina.ipa. iOS only runs apps that are signed. Mina.ipa isn't, so use a tool that
  signs it for you and installs it, for example

    iloader     Windows, Linux, macOS    https://github.com/nab138/iloader
    Sideloadly  Windows, macOS           https://sideloadly.io
    Feather     on the iPhone or iPad    https://github.com/claration/Feather

  Only Feather has been tried so far, and it works. It needs a certificate from a paid Apple developer account. Send
  Mina.ipa to the device (AirDrop from a Mac, or any way that puts it in the Files app), import it in Feather, sign and
  install it. Leave Feather's signing options as they are, above all the ones about Liquid Glass, which change the
  game's program. Have about 4 GB free: for a while there are several copies of the app. If you already have the game on
  the device, change the name while signing, so you can tell the two apart. Feather may add a few characters to the
  app's id. To update the app later, sign it with exactly the same id, or it becomes a second app without your save.

  Then turn on Developer Mode on the device: Settings, Privacy & Security, Developer Mode.

  With a free Apple ID the app stops opening after seven days. Install it again with the same tool and the same
  Apple ID, without deleting it first, so your save stays.


Good to know

  - Your save can be kept in Steam Cloud. The app offers this when it starts.
  - In the game, Options > Video has Max FPS (60 or 120) and Filter (Off, CRT, HD, LCD).
  - Deleting the app deletes its save.
  - Nobody has tried the script on Linux yet. Please report how it goes.
  - After an update of the game this script may say that the version is different. It then needs an update too.
  - Mina.ipa contains your copy of the game. Please don't share it.
  - This is under the MIT license (LICENSE.txt). So are macos-on-ios by Ross Fisher and hades2-ios by pythontyphon,
    whose code it uses (LICENSE-macos-on-ios.txt, LICENSE-hades2-ios.txt).
