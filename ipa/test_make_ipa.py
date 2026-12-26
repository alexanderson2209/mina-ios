"""Tests for make_ipa.py with a tiny made-up game and stand-ins for DepotDownloader and Apple's tools. Nothing here goes online.
usage: python3 test_make_ipa.py   (also with the oldest Python it supports, /usr/bin/python3 on a Mac)"""
import contextlib
import hashlib
import http.server
import io
import json
import plistlib
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import unittest
import zipfile
import zlib
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path[:0] = [str(HERE), str(HERE.parent / "converter/tools")]
import make_ipa  # noqa: E402

PROGRAM = "Contents/MacOS/MinaTheHollower"


def png(size, colour):
    chunk = lambda kind, body: struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    rows = b"".join(b"\0" + bytes(colour) * size for _ in range(size))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def mac_program(marker=b"code", room=0x400):
    """The least that looks like a Mac program: one library, a signature at the end."""
    library = b"/usr/lib/libSystem.B.dylib\0"
    commands = [struct.pack("<II16s4Q4I", 0x19, 152, b"__TEXT", 0x100000000, 0x4000, 0, 0x4000, 5, 5, 1, 0)
                + struct.pack("<16s16sQQ8I", b"__text", b"__TEXT", 0x100000000 + room, 4, room, 2, 0, 0, 0, 0, 0, 0),
                struct.pack("<II16s4Q4I", 0x19, 72, b"__LINKEDIT", 0x100004000, 0x4000, 0x4000, 48, 1, 1, 0, 0),
                struct.pack("<6I", 0x32, 24, 1, 11 << 16, 11 << 16, 0),
                struct.pack("<6I", 0xc, 56, 24, 2, 0, 0) + library.ljust(32, b"\0"),
                struct.pack("<4I", 0x1d, 16, 0x4000 + 16, 32)]
    body = b"".join(commands)
    data = struct.pack("<8I", 0xfeedfacf, 0x100000c, 0, 2, len(commands), len(body), 0, 0) + body
    return data.ljust(room, b"\0") + marker.ljust(0x4000 - room, b"\0") + b"names".ljust(16, b"\0") + b"S" * 32


class MakeIPATests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name).resolve()
        self.parts = self.home / "parts"
        (self.parts / "Frameworks").mkdir(parents=True)
        (self.parts / "Frameworks/libShim_Test.dylib").write_bytes(b"library")
        (self.parts / "Info.plist").write_bytes(plistlib.dumps({"SHIMMacRoot": "Mac", "CFBundleIdentifier": "local.test"}))
        self.game = self.make_game(self.home / "elsewhere")
        data = (self.game / PROGRAM).read_bytes()
        picture = "Contents/Resources/icon.icns"
        self.recipe = {
            "files": [{"path": PROGRAM, "program": True, "sha256": hashlib.sha256(data).hexdigest(), "minos": 17 << 16, "sdk": 27 << 16,
                       "libraries": {"/usr/lib/libSystem.B.dylib": "@rpath/libShim_Test.dylib"}, "patches": []}],
            "contents": {n: {"size": (self.game / n).stat().st_size, "sha256": hashlib.sha256((self.game / n).read_bytes()).hexdigest()} for n in (picture, "Contents/Resources/data/level 1.bin")},
            "manifest": "123", "version": "1.0", "icon": picture, "background": "4494a5", "icons": {"AppIcon60x60@2x.png": 120}}
        with tempfile.TemporaryDirectory() as work:
            made = make_ipa.converted(self.game, dict(self.recipe, packing=True), Path(work))
        self.recipe["files"][0]["result"] = hashlib.sha256(made[PROGRAM]).hexdigest()
        self.save()
        for name, value in {"HERE": self.home, "PARTS": self.parts, "installed": lambda: None, "TOOLS": {}}.items():
            patch = mock.patch.object(make_ipa, name, value)
            patch.start()
            self.addCleanup(patch.stop)

    def save(self):
        (self.parts / "recipe.plist").write_bytes(plistlib.dumps(self.recipe))

    @staticmethod
    def make_game(folder):
        app = folder / make_ipa.GAME
        for name, data in {PROGRAM: mac_program(), "Contents/Resources/icon.icns": b"icns" + struct.pack(">I", 0),
                           "Contents/Resources/data/level 1.bin": b"level" * 1000, "Contents/Info.plist": b"left out"}.items():
            (app / name).parent.mkdir(parents=True, exist_ok=True)
            (app / name).write_bytes(data)
        with open(app / "Contents/Resources/icon.icns", "ab") as f:
            for kind, picture in ((b"ic07", png(32, (255, 0, 0, 255))), (b"ic08", png(64, (0, 0, 255, 255)))):
                f.write(kind + struct.pack(">I", len(picture) + 8) + picture)
        return app

    def run_script(self, *arguments, answer=""):
        said = io.StringIO()
        with mock.patch.object(sys, "argv", ["make_ipa.py", *map(str, arguments)]), mock.patch("builtins.input", side_effect=answer if isinstance(answer, list) else [answer]), contextlib.redirect_stdout(said):
            make_ipa.main()
        return said.getvalue()

    def refuses(self, words, *arguments, **more):
        with self.assertRaises(make_ipa.Problem) as problem:
            self.run_script(*arguments, **more)
        self.assertIn(words, str(problem.exception))
        self.assertEqual([p for p in self.home.rglob("*.ipa*")], [])

    # The app

    def test_makes_the_app(self):
        out = self.home / "Mina.ipa"
        self.run_script(self.game.parent, "-o", out, "--bundle-id", "my.own.id")
        z = zipfile.ZipFile(out)
        self.assertIsNone(z.testzip())
        root = "Payload/MinaTheHollower.app/"
        modes = {i.filename[len(root):]: i.external_attr >> 16 for i in z.infolist()}
        self.assertEqual(modes, {"Info.plist": 0o100644, "AppIcon60x60@2x.png": 0o100644, "Frameworks/libShim_Test.dylib": 0o100755, "MinaTheHollower": 0o100755,
                                 "Mac/Contents/Resources/icon.icns": 0o100644, "Mac/Contents/Resources/data/level 1.bin": 0o100644})
        self.assertEqual(plistlib.loads(z.read(root + "Info.plist"))["CFBundleIdentifier"], "my.own.id")
        program = z.read(root + "MinaTheHollower")
        self.assertIn(b"@rpath/libShim_Test.dylib\0", program)
        self.assertNotIn(b"/usr/lib/libSystem", program)
        self.assertEqual(list(self.home.glob("*.part")), [])

    @unittest.skipUnless(sys.platform == "darwin", "codesign is on Macs only")
    def test_codesign_accepts_the_placeholder_signature(self):
        out = self.home / "Mina.ipa"
        self.run_script(self.game, "-o", out)
        program = self.home / "program"
        program.write_bytes(zipfile.ZipFile(out).read("Payload/MinaTheHollower.app/MinaTheHollower"))
        self.assertEqual(subprocess.run(["codesign", "--verify", "--strict", str(program)], capture_output=True, text=True).stderr, "")
        data = bytearray(program.read_bytes())
        data[0x900] ^= 1
        program.write_bytes(data)
        self.assertNotEqual(subprocess.run(["codesign", "--verify", str(program)], capture_output=True).returncode, 0)

    def test_icon_has_the_art_in_the_middle_of_the_colour(self):
        data = make_ipa.icons(self.game, self.recipe)["AppIcon60x60@2x.png"]
        packed = data[data.index(b"IDAT") + 4:data.index(b"IEND") - 8]
        raw = zlib.decompress(packed)
        at = lambda x, y: tuple(raw[y * (3 * 120 + 1) + 1 + 3 * x:][:3])
        self.assertEqual([at(0, 0), at(14, 60), at(15, 60), at(60, 60), at(104, 104), at(105, 60)],
                         [(0x44, 0x94, 0xa5)] * 2 + [(0, 0, 255)] * 3 + [(0x44, 0x94, 0xa5)])

    def test_reads_every_kind_of_png_row(self):
        size, want, body, above = 5, [], b"", bytes(20)
        for y in range(size):
            row, line = bytes((x * 37 + y * 91) & 255 for x in range(4 * size)), bytearray([y])
            for i, v in enumerate(row):
                left, up, corner = row[i - 4] if i > 3 else 0, above[i], above[i - 4] if i > 3 else 0
                p = left + up - corner
                line.append((v - [0, left, up, (left + up) // 2, min((left, up, corner), key=lambda c: abs(p - c))][y]) & 255)
            body, above = body + bytes(line), row
            want.append(bytearray(row))
        chunk = lambda kind, b: struct.pack(">I", len(b)) + kind + b + b"\0" * 4
        data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(body)) + chunk(b"IEND", b"")
        self.assertEqual(make_ipa.pixels(data), (size, want))

    # What can be wrong with the game

    def test_refuses_another_version(self):
        (self.game / PROGRAM).write_bytes(mac_program(b"new code"))
        self.refuses("different version", self.game, "-o", self.home / "Mina.ipa")

    def test_refuses_an_incomplete_game(self):
        (self.game / "Contents/Resources/data/level 1.bin").write_bytes(b"half")
        self.refuses("missing or incomplete", self.game, "-o", self.home / "Mina.ipa")

    def test_refuses_a_file_of_the_right_size_with_other_contents(self):
        path = self.game / "Contents/Resources/data/level 1.bin"
        path.write_bytes(bytes(path.stat().st_size))
        self.refuses("damaged or was changed", self.game, "-o", self.home / "Mina.ipa")

    def test_refuses_the_windows_version(self):
        (self.home / "windows").mkdir()
        (self.home / "windows/Mina.exe").write_bytes(b"MZ")
        self.refuses("Windows and Linux versions", self.home / "windows")

    def test_refuses_a_result_that_was_never_tested(self):
        self.recipe["files"][0]["result"] = "0" * 64
        self.save()
        self.refuses("didn't come out as expected", self.game, "-o", self.home / "Mina.ipa")

    def test_refuses_a_missing_output_folder(self):
        self.refuses("There is no folder", self.game, "-o", self.home / "nowhere/Mina.ipa")

    def test_keeps_an_older_app_when_writing_fails(self):
        out = self.home / "Mina.ipa"
        out.write_bytes(b"older")
        with mock.patch.object(make_ipa.os, "replace", side_effect=PermissionError("in use")), self.assertRaises(OSError):
            self.run_script(self.game, "-o", out)
        self.assertEqual(out.read_bytes(), b"older")
        self.assertEqual(list(self.home.glob("*.part")), [])

    # Getting it from Steam

    def serve(self, status=0):
        """A stand-in for DepotDownloader, offered by a server on this computer."""
        self.make_game(self.home / "steam")
        program = (f"#!{sys.executable}\nimport shutil, sys, json\nfrom pathlib import Path\na = sys.argv[1:]\n"
                   f"Path({str(self.home / 'asked')!r}).write_text(json.dumps(a))\n"
                   f"p = Path({str(self.home / 'data/IsolatedStorage/new/AssemFiles/account.config')!r}); p.parent.mkdir(parents=True, exist_ok=True); p.write_text('sign-in')\n"
                   f"if {status}: sys.exit({status})\nshutil.copytree({str(self.home / 'steam')!r}, a[a.index('-dir') + 1], dirs_exist_ok=True)\n")
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as z:
            z.writestr("DepotDownloader", program)
        data = data.getvalue()

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.end_headers()
                self.wfile.write(data)

            def log_message(self, *_):
                pass
        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        names = [f"DepotDownloader-{s}-{m}.zip" for s in ("macos", "linux") for m in ("x64", "arm64")]
        for name, value in {"TOOL_URL": f"http://127.0.0.1:{server.server_port}/", "TOOLS": {n: (len(data), hashlib.sha256(data).hexdigest()) for n in names}}.items():
            patch = mock.patch.object(make_ipa, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        for patch in (mock.patch.object(make_ipa.shutil, "which", return_value=None), mock.patch.object(make_ipa.sys, "platform", "linux"),
                      mock.patch.dict(make_ipa.os.environ, {"XDG_DATA_HOME": str(self.home / "data")})):
            patch.start()
            self.addCleanup(patch.stop)

    def test_downloads_the_mac_version_with_a_code(self):
        self.serve()
        out = self.home / "Mina.ipa"
        self.run_script("-o", out, answer="y")
        self.assertTrue(out.is_file())
        self.assertEqual((self.home / "asked").read_text(), '["-app", "1875580", "-depot", "1875584", "-manifest", "123", "-os", "macos", "-dir", "%s", "-validate", "-qr"]' % (self.home / "game"))
        (self.home / "asked").unlink()
        self.run_script("-o", out)  # the second time everything is there: no question, no download
        self.assertFalse((self.home / "asked").exists())

    def test_signs_in_with_an_account_name(self):
        self.serve()
        self.run_script("-o", self.home / "Mina.ipa", "--account", "someone", answer="yes")
        self.assertIn('"-username", "someone"]', (self.home / "asked").read_text())

    def test_downloads_nothing_without_a_yes(self):
        self.serve()
        self.refuses("Nothing was downloaded", answer="")
        self.assertFalse((self.home / "tool").exists())

    def test_never_runs_a_file_it_doesnt_know(self):
        self.serve()
        make_ipa.TOOLS = {n: (size, "0" * 64) for n, (size, _) in make_ipa.TOOLS.items()}
        self.refuses("isn't the file this script expects", answer="y")
        self.assertFalse((self.home / "tool").exists() or (self.home / "asked").exists())

    def test_says_so_when_steam_refuses(self):
        self.serve(status=1)
        self.refuses("wasn't downloaded", answer="y")

    def test_leaves_no_sign_in_behind(self):
        own = self.home / "data/IsolatedStorage/own/AssemFiles/account.config"  # from using the same tool for something else
        own.parent.mkdir(parents=True)
        own.write_text("own")
        for status in (0, 1):
            self.serve(status)
            with contextlib.suppress(make_ipa.Problem):
                self.run_script("--download", "-o", self.home / "Mina.ipa", answer="y")
            self.assertTrue((self.home / "asked").is_file())
            self.assertEqual(list(self.home.rglob("account.config")), [own])
            (self.home / "asked").unlink()
            make_ipa.shutil.rmtree(self.home / "tool")
            make_ipa.shutil.rmtree(self.home / "steam")

    def test_carries_on_after_a_stopped_download(self):
        self.serve()
        left = self.make_game(self.home / "game")  # what a stopped download leaves: every file there, but not filled in
        (left / "Contents/Resources/data/level 1.bin").write_bytes(bytes(5000))
        self.run_script("-o", self.home / "Mina.ipa", answer="y")
        self.assertIn("-validate", (self.home / "asked").read_text())
        self.assertTrue((self.home / "Mina.ipa").is_file())

    def test_downloads_again_when_made_for_another_version(self):
        self.serve()
        self.run_script("-o", self.home / "Mina.ipa", answer="y")
        (self.home / "asked").unlink()
        self.recipe["manifest"] = "456"
        self.save()
        self.run_script("-o", self.home / "Mina.ipa")
        self.assertIn('"456"', (self.home / "asked").read_text())

    # Installing it from a Mac

    PHONE = ("My iPhone", "UDID-1", "wired", "enabled")
    NETWORK = [("One", "UDID-1", "localNetwork", "enabled"), ("Two", "UDID-2", "localNetwork", "enabled")]

    def apple(self, devices=(PHONE,), teams=("AAAAAAAAAA",), refuse=None):
        """Stands in for Apple's tools. Returns what they were asked, in order."""
        asked, certificates = [], {}
        for team in teams:
            der = b"\x55\x04\x0b\x0c\x02G3" + b"\x55\x04\x0b\x0c\x0a" + team.encode() + b"\x55\x04\x0a\x0c\x07Company"
            certificates[hashlib.sha1(der).hexdigest().upper()] = der

        def mac(*command, failed=None):
            asked.append(command)
            words = " ".join(command)
            if refuse and refuse in words:
                if failed:
                    raise make_ipa.Problem(failed)
                return "x.swift: error: No Accounts\n"
            if "list devices" in words:
                Path(command[-1]).write_text(json.dumps({"result": {"devices": [
                    {"deviceProperties": {"name": name, "developerModeStatus": mode}, "connectionProperties": {"transportType": how, "pairingState": "paired"},
                     "hardwareProperties": {"udid": udid, "reality": "simulated" if how == "sameMachine" else "physical", "deviceType": "iPhone"}}
                    for name, udid, how, mode in devices]}}))
            elif "find-identity" in words:
                lines = [f'  {i}) {sha1} "Apple Development: Someone (XXXXXXXXXX)"' for i, sha1 in enumerate(certificates, 1)]
                return "\n".join(lines + [f'  8) {"0" * 40} "Apple Development: Old (YYYYYYYYYY)" (CSSMERR_TP_CERT_REVOKED)', f'  9) {"1" * 40} "Apple Distribution: Company (AAAAAAAAAA)"'])
            elif "find-certificate" in words:
                return "".join(map(ssl.DER_cert_to_PEM_cert, certificates.values()))
            elif command[0] == "xcodebuild":
                project = plistlib.loads((Path(command[2]) / "project.pbxproj").read_bytes())
                settings = next(o["buildSettings"] for o in project["objects"].values() if o.get("buildSettings"))
                made = Path(command[command.index("-derivedDataPath") + 1]) / "Products/App.app"
                made.mkdir(parents=True)
                (made / "embedded.mobileprovision").write_text(settings["DEVELOPMENT_TEAM"])
            elif "cms" in command:
                der = next(d for d in certificates.values() if Path(command[-1]).read_bytes() in d)
                return plistlib.dumps({"DeveloperCertificates": [b"someone else's", der], "Entitlements": {"get-task-allow": True}}).decode()
            elif "--entitlements" in command:
                self.entitlements = plistlib.loads(Path(command[command.index("--entitlements") + 1]).read_bytes())
            elif "install" in command:
                app = Path(command[-1])
                self.installed = {str(p.relative_to(app)): p.stat().st_mode & 0o777 for p in app.rglob("*") if p.is_file()}
                self.plist = plistlib.loads((app / "Info.plist").read_bytes())
            return ""
        for name, value in {"mac": mac, "has_xcode": lambda: True}.items():
            patch = mock.patch.object(make_ipa, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        return asked

    def test_signs_and_installs(self):
        asked = self.apple()
        said = self.run_script(self.game, "--install", "--name", "Test")
        self.assertIn("Installing on My iPhone as com.aaaaaaaaaa.minaipa", said)
        inner, outer, put = asked[-3:]
        self.assertEqual((inner[0], [Path(f).name for f in inner[4:]]), ("codesign", ["libShim_Test.dylib"]))  # what is inside first, the app last
        self.assertEqual((outer[0], Path(outer[-1]).name, outer[3]), ("codesign", make_ipa.APP, inner[3]))
        self.assertEqual(put[:-1], ("xcrun", "devicectl", "device", "install", "app", "--device", "UDID-1"))
        self.assertEqual(self.entitlements, {"application-identifier": "AAAAAAAAAA.com.aaaaaaaaaa.minaipa", "com.apple.developer.team-identifier": "AAAAAAAAAA", "get-task-allow": True})
        self.assertEqual(self.installed, {"Info.plist": 0o644, "embedded.mobileprovision": 0o644, "AppIcon60x60@2x.png": 0o644, "Frameworks/libShim_Test.dylib": 0o755,
                                          "MinaTheHollower": 0o755, "Mac/Contents/Resources/icon.icns": 0o644, "Mac/Contents/Resources/data/level 1.bin": 0o644})
        self.assertEqual((self.plist["CFBundleIdentifier"], self.plist["CFBundleDisplayName"]), ("com.aaaaaaaaaa.minaipa", "Test"))
        self.assertFalse(Path(put[-1]).exists())  # nothing left behind
        self.assertEqual(list(self.home.rglob("*.ipa*")), [])

    def test_takes_the_one_device_on_a_cable(self):
        asked = self.apple(devices=[*self.NETWORK[1:], ("Simulator", "UDID-3", "sameMachine", None), self.PHONE])
        self.run_script(self.game, "--install")
        self.assertIn("UDID-1", asked[-1])

    def test_asks_which_device_and_team(self):
        asked = self.apple(devices=self.NETWORK, teams=("AAAAAAAAAA", "BBBBBBBBBB"))
        self.run_script(self.game, "--install", answer=["2", "2"])
        self.assertIn("UDID-2", asked[-1])
        self.assertEqual(self.entitlements["com.apple.developer.team-identifier"], "BBBBBBBBBB")
        self.run_script(self.game, "--install", "--device", "One", "--team", "AAAAAAAAAA", answer=[])  # nothing left to ask
        self.assertIn("UDID-1", asked[-1])

    def test_installs_nothing_without_an_answer(self):
        for answer in ("", "0", "3", "x"):
            asked = self.apple(devices=self.NETWORK)
            self.refuses("Nothing was chosen", self.game, "--install", answer=answer)
            self.assertEqual(len(asked), 1)

    def test_says_what_is_missing_for_installing(self):
        for words, stand_in, arguments in (("Connect it with a cable", {"devices": []}, []), ("no device called Nope", {}, ["--device", "Nope"]),
                                           ("Turn on Developer Mode", {"devices": [("My iPhone", "UDID-1", "wired", "disabled")]}, []),
                                           ("no Apple Development certificate on", {"teams": []}, []), ("certificate of team CCCCCCCCCC", {}, ["--team", "CCCCCCCCCC"]),
                                           ("No Accounts", {"refuse": "xcodebuild"}, []), ("Signing didn't work", {"refuse": "codesign -f"}, []),
                                           ("My iPhone didn't take the app", {"refuse": "install"}, [])):
            with self.subTest(words):
                self.apple(**stand_in)
                self.refuses(words, self.game, "--install", *arguments)

    def test_installing_checks_the_game_too(self):
        path = self.game / "Contents/Resources/data/level 1.bin"
        path.write_bytes(bytes(path.stat().st_size))
        asked = self.apple()
        self.refuses("damaged or was changed", self.game, "--install")
        self.assertFalse([c for c in asked if c[0] == "codesign" or "install" in c])

    def test_installing_needs_a_mac_with_xcode(self):
        with mock.patch.object(make_ipa, "has_xcode", return_value=False):
            self.refuses("needs a Mac with Xcode", self.game, "--install")

    def test_asks_what_to_do_only_where_there_is_a_choice(self):
        with contextlib.chdir(self.home) if hasattr(contextlib, "chdir") else contextlib.nullcontext(), mock.patch.object(sys.stdin, "isatty", return_value=True):
            asked = self.apple()
            self.run_script(self.game, answer="2")
            self.assertIn("install", asked[-1])
            count = len(asked)
            if hasattr(contextlib, "chdir"):  # Python 3.11
                for arguments, answer in (([], ["1"]), (["--ipa"], [])):
                    self.run_script(self.game, *arguments, answer=answer)
                    (self.home / "Mina.ipa").unlink()
                with mock.patch.object(make_ipa, "has_xcode", return_value=False):
                    self.run_script(self.game, answer=[])
                self.assertTrue((self.home / "Mina.ipa").is_file())
            self.assertEqual(len(asked), count)

    def test_names_the_right_download_for_each_system(self):
        with mock.patch.object(make_ipa.shutil, "which", return_value=None):
            for system, machine, name in (("win32", "AMD64", "windows-x64"), ("win32", "ARM64", "windows-arm64"), ("linux", "x86_64", "linux-x64"),
                                          ("linux", "aarch64", "linux-arm64"), ("darwin", "arm64", "macos-arm64")):
                with mock.patch.object(make_ipa.sys, "platform", system), mock.patch.object(make_ipa.platform, "machine", return_value=machine):
                    with self.assertRaises(make_ipa.Problem) as problem:
                        make_ipa.tool()
                    self.assertIn(f"DepotDownloader-{name}.zip", str(problem.exception))


if __name__ == "__main__":
    unittest.main()
