#!/usr/bin/env python3
"""Makes an iPhone and iPad app from your own copy of Mina the Hollower.

    python3 make_ipa.py --ipa       makes Mina.ipa, an unsigned app to install with a tool of your choice
    python3 make_ipa.py --install   signs the app and installs it on the connected iPhone or iPad (Mac with Xcode only)

Without either, it asks on a Mac with Xcode and makes Mina.ipa everywhere else. It finds the Mac version of the game, or
downloads it from your Steam account. To use another copy, add its path (Mina the Hollower.app, or the folder it is in).

Runs on Windows, Linux and Mac with Python 3.9 or later. The app contains the game, so it is for your own devices only.
"""
import argparse
import hashlib
import io
import json
import os
import platform
import plistlib
import re
import shutil
import ssl
import struct
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
import zlib
from pathlib import Path

if sys.version_info < (3, 9):
    sys.exit("This needs Python 3.9 or later: https://www.python.org/downloads/")

HERE = Path(__file__).resolve().parent
PARTS = HERE / "parts"  # made by scripts/pack.sh
sys.path.insert(0, str(PARTS))

GAME = "Mina the Hollower.app"
APP = "MinaTheHollower.app"
STEAM_APP, STEAM_DEPOT = "1875580", "1875584"
# SteamRE's DepotDownloader (GPL-2.0) runs as a program of its own. Each download is checked against this list.
TOOL_URL = "https://github.com/SteamRE/DepotDownloader/releases/download/DepotDownloader_3.4.0/"
TOOLS = {  # size, SHA-256
    "DepotDownloader-linux-arm64.zip": (32026406, "d9fb612ccebc1db8eeea3b4045d2221ec70431381393ce908fb72f01d4f9c812"),
    "DepotDownloader-linux-x64.zip": (33442357, "a999dec66b4850fc961bd50366696d23c2d0fad7b18790e6a5647b2f19097a53"),
    "DepotDownloader-macos-arm64.zip": (32245964, "60e80c7c496f3f9a079cd3c62036b35d088c27bc0149baf38f009eb57a52f6a5"),
    "DepotDownloader-macos-x64.zip": (33808980, "3214b689564d73e9342a8a4aef693de6ad3d293801b0f300a4466f60ec75befb"),
    "DepotDownloader-windows-arm64.zip": (32428618, "1449ba47775e9974036e615bedf00d72bef747cc5b93a78048ed4e0b2c63b2b3"),
    "DepotDownloader-windows-x64.zip": (33474005, "41c9e9f0df54b3ad02e67a11726756e5c73283bd7c2e1b04acfa5ae4c2ed3767"),
}


class Problem(Exception):
    """Something the person can do something about."""


def say(text=""):
    print(text, flush=True)


# --- The game ---------------------------------------------------------------------------------------------------------

def inside(folder):
    """The game's .app in this folder, or the folder itself if that's what it is."""
    folder = Path(folder)
    for app in [folder, folder / GAME, *sorted(folder.glob("*.app"))]:
        if (app / "Contents/MacOS/MinaTheHollower").is_file():
            return app
    return None


def installed():
    """The copy that Steam or GOG put on this Mac. On other systems they only have the version for that system."""
    if sys.platform != "darwin":
        return None
    steam = Path.home() / "Library/Application Support/Steam"
    folders = [steam]
    try:
        text = (steam / "steamapps/libraryfolders.vdf").read_text(encoding="utf-8")
        folders += [Path(p) for p in re.findall(r'"path"\s+"([^"]+)"', text)]
    except OSError:
        pass
    places = [f / "steamapps/common/Mina the Hollower" for f in folders] + [Path("/Applications"), Path.home() / "Applications"]
    return next((app for app in map(inside, places) if app), None)


def size_of(recipe):
    return sum(f["size"] for f in recipe["contents"].values())


def check(app, recipe):
    """Stops unless this is a complete copy of the version the recipe is for."""
    for f in recipe["files"]:
        path = app / f["path"]
        if not path.is_file():
            raise Problem(f"{path.name} is missing from the game in\n  {app}")
        if hashlib.sha256(path.read_bytes()).hexdigest() != f["sha256"]:
            raise Problem(f"The game in\n  {app}\nis a different version from the one this was made for ({recipe['version']}).\n"
                          "Look for a newer copy of this script, or run it with --download to get the right version from Steam.")
    wrong = [name for name, f in recipe["contents"].items()
             if not (app / name).is_file() or (app / name).stat().st_size != f["size"]]
    if wrong:
        raise Problem(f"{len(wrong)} of the game's files are missing or incomplete, such as\n  {app / wrong[0]}\n"
                      "Let Steam check them (Properties, Installed Files, Verify), or run this again with --download.")


# --- Getting it from Steam --------------------------------------------------------------------------------------------

def tool():
    """The path of DepotDownloader, which is downloaded once if the person agrees."""
    program = "DepotDownloader.exe" if sys.platform == "win32" else "DepotDownloader"
    ours = HERE / "tool" / program
    found = ours if ours.is_file() else shutil.which("DepotDownloader")
    if found:
        return str(found)
    system = {"win32": "windows", "darwin": "macos"}.get(sys.platform, "linux")
    machine = platform.machine().lower()
    kind = "arm64" if machine in ("arm64", "aarch64") else "x64" if machine in ("amd64", "x86_64") else machine
    name = f"DepotDownloader-{system}-{kind}.zip"
    if name not in TOOLS:
        raise Problem(f"Downloading the game needs DepotDownloader. Get {name} from\n  https://github.com/SteamRE/DepotDownloader/releases\n"
                      f"and unpack it into\n  {ours.parent}")
    size, checksum = TOOLS[name]
    say(f"Getting the game from Steam needs DepotDownloader, a free program by SteamRE.\n  {TOOL_URL}{name} ({size / 1e6:.0f} MB)")
    try:
        answer = input("Download it now? [y/N] ")
    except EOFError:
        answer = ""
    if answer.strip().lower() not in ("y", "yes"):
        raise Problem("Nothing was downloaded.")
    with urllib.request.urlopen(TOOL_URL + name, timeout=60) as r:
        data = r.read()
    if hashlib.sha256(data).hexdigest() != checksum:
        raise Problem(f"{name} isn't the file this script expects, so it wasn't used.")
    ours.parent.mkdir(exist_ok=True)
    zipfile.ZipFile(io.BytesIO(data)).extractall(ours.parent)
    ours.chmod(0o755)
    return str(ours)


def saved_sign_ins():
    """Where DepotDownloader keeps Steam sign-ins. It writes one after every sign-in, also without being asked to remember it."""
    home = Path.home()
    folder = {"win32": os.environ.get("LOCALAPPDATA") or home / "AppData/Local", "darwin": home / "Library/Application Support"}.get(
        sys.platform, os.environ.get("XDG_DATA_HOME") or home / ".local/share")
    return set((Path(folder) / "IsolatedStorage").glob("**/account.config"))


def download(recipe, account):
    """Has DepotDownloader fetch the Mac version, exactly the one the recipe is for. A second run picks up where it stopped."""
    folder, finished = HERE / "game", HERE / "game/finished.txt"
    need = 2.5 * size_of(recipe)
    if shutil.disk_usage(HERE).free < need:
        raise Problem(f"This needs about {need / 1e9:.1f} GB of free space in\n  {HERE}")
    program = tool()
    if account:
        say("\nDepotDownloader now asks for your Steam password. This script doesn't see it.\n")
        login = ["-username", account]
    else:
        say("\nDepotDownloader now shows a code. In the Steam app on your phone, open Steam Guard and scan it.\n"
            "If the code doesn't fit, make this window larger.\n")
        login = ["-qr"]
    finished.unlink(missing_ok=True)
    others = saved_sign_ins()  # from using DepotDownloader for something else: not ours to remove
    try:
        done = subprocess.run([program, "-app", STEAM_APP, "-depot", STEAM_DEPOT, "-manifest", recipe["manifest"],
                               "-os", "macos", "-dir", str(folder), "-validate", *login])
    except OSError as e:
        raise Problem(f"DepotDownloader didn't start: {e}")
    finally:
        for file in saved_sign_ins() - others:
            file.unlink()
    app = inside(folder)
    if done.returncode or not app:
        raise Problem("The game wasn't downloaded; the reason is above. You can run this again, and it will carry on where it stopped.\n"
                      "The Steam account has to own Mina the Hollower.")
    finished.write_text(recipe["manifest"])
    return app


def downloaded(recipe):
    """An earlier download, if it finished and is the right version. A stopped one can look complete: its files have their full size."""
    finished = HERE / "game/finished.txt"
    return inside(HERE / "game") if finished.is_file() and finished.read_text() == recipe["manifest"] else None


# --- The icon ---------------------------------------------------------------------------------------------------------

def pixels(png):
    """(width, rows of RGBA bytes) of a square PNG with 8 bits per channel and transparency, which is what .icns files hold."""
    at, packed, width = 8, b"", 0
    while at < len(png):
        length, kind = struct.unpack_from(">I4s", png, at)
        body = png[at + 8:at + 8 + length]
        if kind == b"IHDR":
            width, height, depth, colour, _, _, interlaced = struct.unpack(">IIBBBBB", body)
            if width != height or (depth, colour, interlaced) != (8, 6, 0):
                raise ValueError("unexpected kind of PNG")
        elif kind == b"IDAT":
            packed += body
        at += 12 + length
    data, stride, rows, above = zlib.decompress(packed), 4 * width, [], bytes(4 * width)
    for y in range(width):
        method, row = data[y * (stride + 1)], bytearray(data[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride if method else 0):
            left, up, corner = row[i - 4] if i > 3 else 0, above[i], above[i - 4] if i > 3 else 0
            if method == 4:  # whichever is nearest to left + up - corner
                a, b, c = abs(up - corner), abs(left - corner), abs(left + up - 2 * corner)
                guess = left if a <= b and a <= c else up if b <= c else corner
            else:
                guess = (0, left, up, (left + up) // 2)[method]
            row[i] = (row[i] + guess) & 255
        rows.append(row)
        above = row
    return width, rows


def icon(art, size, background):
    """The Mac icon at three quarters of the size on a solid square, as PNG. iOS icons can't have see-through parts."""
    width, rows = art
    edges = [min(max((i / size - 0.125) / 0.75, 0), 1) * width for i in range(size + 1)]
    out = b""
    # How much of each column and row of the art falls into each pixel of the icon.
    shares = []
    for i in range(size):
        a, b = edges[i], edges[i + 1]
        shares.append([(k, min(b, k + 1) - max(a, k)) for k in range(int(a), min(int(b) + 1, width)) if min(b, k + 1) > max(a, k)])
    whole = 0.75 * size
    for y in range(size):
        line = bytearray(b"\0")
        for x in range(size):
            total, cover = [0.0, 0.0, 0.0], 0.0
            for row, high in shares[y]:
                r = rows[row]
                for column, wide in shares[x]:
                    alpha = r[4 * column + 3] * high * wide / 255
                    if alpha:
                        cover += alpha
                        for c in range(3):
                            total[c] += r[4 * column + c] * alpha
            scale = (whole / width) ** 2  # the area of one pixel of the art, in pixels of the icon
            line += bytes(min(255, round(total[c] * scale + background[c] * (1 - min(cover * scale, 1)))) for c in range(3))
        out += line
    chunk = lambda kind, body: struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(out, 9)) + chunk(b"IEND", b""))


def icons(app, recipe):
    """{file name: PNG} made from the largest picture in the game's .icns."""
    data, at, best = (app / recipe["icon"]).read_bytes(), 8, b""
    while at + 8 <= len(data):
        length = struct.unpack_from(">I", data, at + 4)[0]
        body = data[at + 8:at + length]
        if body.startswith(b"\x89PNG") and struct.unpack_from(">I", body, 16) > (struct.unpack_from(">I", best, 16) if best else (0,)):
            best = body
        at += max(length, 8)
    art, background = pixels(best), bytes.fromhex(recipe["background"])
    return {name: icon(art, size, background) for name, size in recipe["icons"].items()}


# --- The app ----------------------------------------------------------------------------------------------------------

def converted(app, recipe, work):
    """The game's program files, made to run on iOS. Their checksums show that they came out as they did when they were tested."""
    import macho
    result = {}
    for f in recipe["files"]:
        path = work / Path(f["path"]).name
        shutil.copyfile(app / f["path"], path)
        macho.retarget(path, f["minos"], f["sdk"], f["libraries"])
        macho.align_string_pool(path)
        for p in f["patches"]:
            macho.patch_instruction(path, p["function"], p["old"], p["new"])
        macho.sign_ad_hoc(path, path.stem, f["program"])
        data = path.read_bytes()
        if f.get("result", "") != hashlib.sha256(data).hexdigest() and not recipe.get("packing"):
            raise Problem(f"{path.name} didn't come out as expected. Please report this, with your system and Python version ({platform.platform()}, {platform.python_version()}).")
        result[f["path"]] = data
    return result


class Entry:
    """One file of the finished app: ready-made data, or a file of the game to copy and check on the way."""

    def __init__(self, name, data=None, source=None, checksum=None, program=False):
        self.name, self.data, self.source, self.checksum, self.program = name, data, source, checksum, program

    def blocks(self):
        if self.source is None:
            yield self.data
            return
        seen = hashlib.sha256()
        with open(self.source, "rb") as f:
            while block := f.read(1 << 20):
                seen.update(block)
                yield block
        if seen.hexdigest() != self.checksum:
            raise Problem(f"This file of the game is damaged or was changed:\n  {self.source}\n"
                          "Let Steam check it (Properties, Installed Files, Verify), or run this again with --download.")


def entries(app, recipe, bundle_id=None, name=None):
    """Every file of the finished app."""
    plist = plistlib.loads((PARTS / "Info.plist").read_bytes())
    plist["CFBundleIdentifier"] = bundle_id or plist["CFBundleIdentifier"]
    if name:
        plist["CFBundleDisplayName"] = name
    say("Converting the game")
    with tempfile.TemporaryDirectory() as work:
        programs = converted(app, recipe, Path(work))
    result = [Entry("Info.plist", plistlib.dumps(plist))]
    result += [Entry(file, data) for file, data in icons(app, recipe).items()]
    result += [Entry(f"Frameworks/{p.name}", p.read_bytes(), program=True) for p in sorted((PARTS / "Frameworks").glob("*.dylib"))]
    for f in recipe["files"]:
        result.append(Entry(Path(f["path"]).name if f["program"] else f"{plist['SHIMMacRoot']}/{f['path']}", programs[f["path"]], program=True))
    return result + [Entry(f"{plist['SHIMMacRoot']}/{file}", source=app / file, checksum=f["sha256"]) for file, f in sorted(recipe["contents"].items())]


def progress(files, total):
    """Goes through (entry, its blocks) and shows how far it is, if this is a terminal."""
    written, shown = 0, -1

    def counted(entry):
        nonlocal written, shown
        for block in entry.blocks():
            yield block
            written += len(block)
            if sys.stdout.isatty() and min(written * 100 // total, 100) != shown:
                shown = min(written * 100 // total, 100)
                print(f"\r  {shown}%", end="", flush=True)
    for entry in files:
        yield entry, counted(entry)
    if shown >= 0:
        say()


def write_ipa(files, total, out):
    say("Writing " + out.name)
    part = out.with_name(out.name + ".part")  # so a stopped run doesn't leave something that looks finished
    try:
        with zipfile.ZipFile(part, "w", zipfile.ZIP_DEFLATED, compresslevel=1) as z:
            for entry, blocks in progress(files, total):
                info = zipfile.ZipInfo(f"Payload/{APP}/{entry.name}", (2026, 1, 1, 0, 0, 0))
                info.create_system = 3  # Unix, whatever this runs on: iOS needs the permissions
                info.external_attr = (0o100755 if entry.program else 0o100644) << 16
                info.compress_type = zipfile.ZIP_DEFLATED
                info.file_size = len(entry.data) if entry.source is None else entry.source.stat().st_size
                with z.open(info, "w") as to:
                    for block in blocks:
                        to.write(block)
        os.replace(part, out)
    finally:
        part.unlink(missing_ok=True)


def write_app(files, total, folder):
    say("Putting the app together")
    for entry, blocks in progress(files, total):
        path = folder / entry.name
        path.parent.mkdir(parents=True, exist_ok=True)
        with open(path, "wb") as to:
            for block in blocks:
                to.write(block)
        path.chmod(0o755 if entry.program else 0o644)


# --- Installing it, on a Mac with Xcode -------------------------------------------------------------------------------

def mac(*command, failed=None):
    """Runs one of Apple's tools and returns what it printed. `failed` is what to say when it doesn't work."""
    done = subprocess.run(command, capture_output=True, text=True, errors="replace")
    if done.returncode and failed:
        lines = [line.strip() for line in (done.stderr + done.stdout).splitlines() if line.strip()]
        raise Problem(failed + "\n  " + "\n  ".join([line for line in lines if "error" in line.lower()][:6] or lines[-6:]))
    return done.stdout


def has_xcode():
    return sys.platform == "darwin" and subprocess.run(["xcrun", "--find", "devicectl"], capture_output=True).returncode == 0


def choose(question, options, flag):
    """Which of these [(text, value)]? Asks only if there is more than one."""
    if len(options) == 1:
        return options[0][1]
    say(question)
    for number, (text, _) in enumerate(options, 1):
        say(f"  {number}  {text}")
    try:
        answer = input(f"Number (1 to {len(options)}): ").strip()
    except EOFError:
        answer = ""
    if not answer.isdigit() or not 1 <= int(answer) <= len(options):
        raise Problem(f"Nothing was chosen. Run this again, or use {flag}.")
    return options[int(answer) - 1][1]


def device(wanted=None):
    """(name, id) of the iPhone or iPad to install on: the only one on a cable, or the one the person picks."""
    with tempfile.TemporaryDirectory() as work:
        listing = Path(work) / "devices.json"
        mac("xcrun", "devicectl", "list", "devices", "--json-output", str(listing), failed="Xcode couldn't look for devices:")
        found = json.loads(listing.read_text(encoding="utf-8"))["result"]["devices"]
    found = [(d["deviceProperties"].get("name") or "?", d["hardwareProperties"].get("udid"), d["connectionProperties"].get("transportType") == "wired",
              d["deviceProperties"].get("developerModeStatus")) for d in found
             if d["hardwareProperties"].get("reality") == "physical" and d["hardwareProperties"].get("deviceType") in ("iPhone", "iPad")
             and d["connectionProperties"].get("pairingState") == "paired"]
    if wanted:
        found = [d for d in found if wanted in d[:2]]
    if not found:
        raise Problem((f"There is no device called {wanted}. " if wanted else "No iPhone or iPad found. ")
                      + "Connect it with a cable, unlock it and tap Trust.")
    cable = [d for d in found if d[2]]
    name, udid, _, mode = choose("Which device?", [(d[0] + (" (cable)" if d[2] else " (network)"), d) for d in (cable if len(cable) == 1 else found)], "--device NAME")
    if mode != "enabled":
        raise Problem(f"Turn on Developer Mode on {name} first: Settings, Privacy & Security, Developer Mode.")
    return name, udid


def certificate(der):
    """(team id, team name) from a developer certificate."""
    team = re.search(rb"\x55\x04\x0b[\x0c\x13]\x0a([A-Z0-9]{10})", der)
    names = [der[m.end():m.end() + m[1][0]].decode("utf-8", "replace") for m in re.finditer(rb"\x55\x04\x0a[\x0c\x13]([\x01-\x7f])", der)]
    return (team[1].decode(), names[-1] if names else "?") if team else None


def identities():
    """{SHA-1: (team id, team name)} of the development certificates on this Mac that can sign."""
    usable = {m[1] for m in re.finditer(r'^\s*\d+\) ([0-9A-F]{40}) "(?:Apple Development|iPhone Developer): [^"]*"\s*$',
                                        mac("security", "find-identity", "-v", "-p", "codesigning"), re.M)}
    result = {}
    for pem in re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", mac("security", "find-certificate", "-a", "-p"), re.S):
        der = ssl.PEM_cert_to_DER_cert(pem)
        sha1 = hashlib.sha1(der).hexdigest().upper()
        if sha1 in usable and certificate(der):
            result[sha1] = certificate(der)
    return result


def profile(team, bundle_id, udid, work):
    """Has Xcode get a provisioning profile for this app and device, by building an empty app the same way it builds any other."""
    folder = work / "profile"
    (folder / "App.xcodeproj").mkdir(parents=True)
    (folder / "main.swift").write_text("@main struct A { static func main() {} }\n")
    settings = {"PRODUCT_BUNDLE_IDENTIFIER": bundle_id, "DEVELOPMENT_TEAM": team, "CODE_SIGN_STYLE": "Automatic", "GENERATE_INFOPLIST_FILE": "YES",
                "PRODUCT_NAME": "App", "SDKROOT": "iphoneos", "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "SWIFT_VERSION": "5.0", "TARGETED_DEVICE_FAMILY": "1,2"}
    listed = lambda config: {"isa": "XCConfigurationList", "buildConfigurations": [config], "defaultConfigurationName": "Debug"}
    objects = {
        "P": {"isa": "PBXProject", "buildConfigurationList": "PL", "compatibilityVersion": "Xcode 14.0", "mainGroup": "G", "targets": ["T"]},
        "G": {"isa": "PBXGroup", "children": ["F", "A"], "sourceTree": "<group>"},
        "F": {"isa": "PBXFileReference", "lastKnownFileType": "sourcecode.swift", "path": "main.swift", "sourceTree": "<group>"},
        "A": {"isa": "PBXFileReference", "explicitFileType": "wrapper.application", "path": "App.app", "sourceTree": "BUILT_PRODUCTS_DIR"},
        "T": {"isa": "PBXNativeTarget", "name": "App", "productName": "App", "productType": "com.apple.product-type.application", "productReference": "A",
              "buildConfigurationList": "TL", "buildPhases": ["S"], "buildRules": [], "dependencies": []},
        "S": {"isa": "PBXSourcesBuildPhase", "files": ["B"]}, "B": {"isa": "PBXBuildFile", "fileRef": "F"},
        "PL": listed("PC"), "PC": {"isa": "XCBuildConfiguration", "name": "Debug", "buildSettings": {}},
        "TL": listed("TC"), "TC": {"isa": "XCBuildConfiguration", "name": "Debug", "buildSettings": settings}}
    keys = {k: hashlib.sha1(k.encode()).hexdigest()[:24].upper() for k in objects}  # Xcode's ids are 24 hex digits
    linked = lambda v, k=None: ([linked(x) for x in v] if isinstance(v, list) else keys[v] if isinstance(v, str) and v in keys and k not in ("name", "isa") else v)
    project = {"archiveVersion": "1", "objectVersion": "56", "classes": {}, "rootObject": keys["P"],
               "objects": {keys[k]: {n: v if n == "buildSettings" else linked(v, n) for n, v in o.items()} for k, o in objects.items()}}
    (folder / "App.xcodeproj/project.pbxproj").write_bytes(plistlib.dumps(project))
    said = mac("xcodebuild", "-project", str(folder / "App.xcodeproj"), "-scheme", "App", "-configuration", "Debug", "-destination", f"id={udid}",
               "-derivedDataPath", str(folder / "build"), "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration", "build")
    made = next((folder / "build").glob("**/App.app/embedded.mobileprovision"), None)
    if not made:
        reasons = list(dict.fromkeys(line.split("error:", 1)[1].strip() for line in said.splitlines() if "error:" in line))
        raise Problem("Xcode couldn't get permission from Apple to put the app on this device. Check in Xcode's Settings, under Accounts, that you are signed in.\n  "
                      + "\n  ".join(reasons[:4]))
    return made, plistlib.loads(mac("security", "cms", "-D", "-i", str(made), failed="The profile from Xcode can't be read:").encode())


def install(app, recipe, a):
    """Signs the app with the person's own certificate and puts it on their device."""
    name, udid = device(a.device)
    owned = identities()
    teams = sorted({team for team in owned.values() if not a.team or a.team == team[0]})
    if not teams:
        raise Problem("There is no Apple Development certificate" + (f" of team {a.team}" if a.team else "")
                      + " on this Mac. Make one in Xcode: Settings, Accounts, Manage Certificates.")
    team = choose("Sign as which developer team?", [(f"{title} ({team})", team) for team, title in teams], "--team ID")
    bundle_id = a.bundle_id or f"com.{team.lower()}.minaipa"
    say(f"Installing on {name} as {bundle_id}")
    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        if shutil.disk_usage(work).free < size_of(recipe) + 500e6:
            raise Problem(f"This needs {(size_of(recipe) + 500e6) / 1e9:.1f} GB of free space on this Mac's own disk.")
        say("Getting permission from Apple, through Xcode")
        made, details = profile(team, bundle_id, udid, work)
        signer = next((sha1 for c in details["DeveloperCertificates"] for sha1 in [hashlib.sha1(c).hexdigest().upper()] if sha1 in owned), None)
        if not signer:
            raise Problem("The profile from Xcode is for a certificate that isn't on this Mac. In Xcode: Settings, Accounts, Manage Certificates.")
        folder = work / APP
        files = entries(app, recipe, bundle_id, a.name)
        write_app(files, size_of(recipe), folder)
        shutil.copyfile(made, folder / "embedded.mobileprovision")
        allowed = {"application-identifier": f"{team}.{bundle_id}", "com.apple.developer.team-identifier": team,
                   "get-task-allow": bool(details["Entitlements"].get("get-task-allow"))}
        (work / "entitlements.plist").write_bytes(plistlib.dumps(allowed))
        say("Signing it")
        main_program = next(Path(f["path"]).name for f in recipe["files"] if f["program"])
        inner = [str(folder / f.name) for f in files if f.program and f.name != main_program]
        mac("codesign", "-f", "-s", signer, *inner, failed="Signing didn't work:")
        mac("codesign", "-f", "-s", signer, "--entitlements", str(work / "entitlements.plist"), str(folder), failed="Signing didn't work:")
        say(f"Copying it to {name}")
        mac("xcrun", "devicectl", "device", "install", "app", "--device", udid, str(folder), failed=f"{name} didn't take the app:")
    say(f"\nDone: the game is on {name}. If iOS asks you to trust the developer first, that's in Settings, General, VPN & Device Management.")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("game", nargs="?", help="the Mac version of the game, or the folder it is in")
    what = ap.add_mutually_exclusive_group()
    what.add_argument("--ipa", action="store_true", help="make an unsigned Mina.ipa")
    what.add_argument("--install", action="store_true", help="sign the app and install it on the connected device (Mac with Xcode only)")
    ap.add_argument("-o", "--output", help="where to write the unsigned app (default: Mina.ipa)")
    ap.add_argument("--download", action="store_true", help="get the game from Steam, even if there is a copy on this computer")
    ap.add_argument("--account", help="sign in to Steam with this account name instead of a code to scan")
    ap.add_argument("--bundle-id", help="the app's id. Another id makes a separate app with its own save")
    ap.add_argument("--name", help="the name under the icon")
    ap.add_argument("--device", help="with --install: the name of the iPhone or iPad")
    ap.add_argument("--team", help="with --install: the id of the developer team to sign as")
    a = ap.parse_args()
    if a.install and a.output:
        ap.error("--install doesn't write a file, so it can't go with --output")
    if not (PARTS / "recipe.plist").is_file():
        raise Problem("The parts folder is missing. Unpack the whole download and run the script from there.")
    recipe = plistlib.loads((PARTS / "recipe.plist").read_bytes())
    if a.install and not has_xcode():
        raise Problem("Installing directly needs a Mac with Xcode. Use --ipa instead; README.txt lists tools that install the app.")
    if not (a.ipa or a.install or a.output) and sys.stdin.isatty() and has_xcode():
        a.install = choose("What do you want to do?", [("Make Mina.ipa, an unsigned app to install with a tool of your choice", False),
                                                       ("Sign the app and install it on the connected iPhone or iPad", True)], "--ipa or --install")
    out = Path(a.output or "Mina.ipa").expanduser().resolve()
    if a.game:
        app = inside(Path(a.game).expanduser())
        if not app:
            raise Problem(f"The Mac version of Mina the Hollower isn't in\n  {a.game}\nThe Windows and Linux versions can't be converted. "
                          "Run this without a folder to download the Mac version.")
    else:
        app = None if a.download else downloaded(recipe) or installed()
        app = app or download(recipe, a.account)
    say(f"Game: {app}")
    check(app, recipe)
    if a.install:
        return install(app, recipe, a)
    if not out.parent.is_dir():
        raise Problem(f"There is no folder\n  {out.parent}")
    need = size_of(recipe) + 100e6
    if shutil.disk_usage(out.parent).free < need:
        raise Problem(f"This needs {need / 1e9:.1f} GB of free space in\n  {out.parent}")
    write_ipa(entries(app, recipe, a.bundle_id, a.name), size_of(recipe), out)
    say(f"\nDone: {out} ({out.stat().st_size / 1e6:.0f} MB)\nInstall it on your iPhone or iPad with a tool that signs it for you; README.txt has more.\n"
        "It contains your copy of the game, so please don't share it.")


if __name__ == "__main__":
    status = 0
    sys.stdout.reconfigure(errors="replace")  # a folder name that the Windows terminal can't show
    try:
        main()
    except Problem as e:
        status = f"\n{e}"
    except KeyboardInterrupt:
        status = "\nStopped."
    except OSError as e:  # a full disk, a file in use, no connection
        status = f"\nThat didn't work: {e}"
    if sys.platform == "win32" and len(sys.argv) == 1 and sys.stdin.isatty():  # started with a double click: keep the window open
        say(status or "")
        input("Press Enter to close.")
        sys.exit(1 if status else 0)
    sys.exit(status)
