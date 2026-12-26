"""Is an IPA from make_ipa.py the same as the app that convert_app.py made, apart from signatures, icon and name?
usage: compare.py <Mina.ipa> <converted.app>"""
import hashlib
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ipa, app = zipfile.ZipFile(sys.argv[1]), Path(sys.argv[2])
prefix = "Payload/MinaTheHollower.app/"
theirs = {i.filename[len(prefix):]: i for i in ipa.infolist()}
ours = {str(p.relative_to(app)): p for p in app.rglob("*") if p.is_file()}
bad = 0


def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)


signing = {n for n in ours if n.startswith("_CodeSignature/")} | {"embedded.mobileprovision", "Assets.car"}
icons = {n for n in set(theirs) | set(ours) if n.startswith("AppIcon")}
junk = {n for n in ours if Path(n).name.startswith(("._", ".DS_Store"))}
check(all(i.filename.startswith(prefix) for i in ipa.infolist()), "everything is in one app")
check(set(ours) - signing - icons - junk == set(theirs) - icons, f"same {len(theirs) - len(icons)} files, besides the icon and signing")
print("     missing:", sorted(set(ours) - signing - icons - junk - set(theirs)), "extra:", sorted(set(theirs) - icons - set(ours)), "left out:", sorted(junk))
programs, same, modes = [], 0, True
for name in sorted(set(ours) & set(theirs) - icons - {"Info.plist"}):
    with ipa.open(name and prefix + name) as f:
        head = f.read(4)
        is_program = head == b"\xcf\xfa\xed\xfe"
        modes &= theirs[name].external_attr >> 16 == (0o100755 if is_program else 0o100644)
        if is_program:
            programs.append(name)
            continue
        h = hashlib.sha256(head)
        while block := f.read(1 << 20):
            h.update(block)
    if h.digest() == hashlib.sha256(ours[name].read_bytes()).digest():
        same += 1
    else:
        check(False, name)
check(same + len(programs) == len(set(ours) & set(theirs) - icons - {"Info.plist"}), f"{same} files are identical")
check(modes, "permissions")
with tempfile.TemporaryDirectory() as work:
    for name in programs:
        path = Path(work) / Path(name).name
        path.write_bytes(ipa.read(prefix + name))
        r = subprocess.run([sys.executable, str(Path(__file__).parent.parent / "converter/tools/compare_macho.py"), str(ours[name]), str(path)], capture_output=True, text=True)
        check(r.returncode == 0, f"{name}: same but for the signature" + ("" if r.returncode == 0 else "\n" + r.stdout[:600]))
        v = subprocess.run(["codesign", "--verify", "--strict", str(path)], capture_output=True, text=True)
        check(v.returncode == 0, f"{name}: codesign accepts its placeholder signature {v.stderr.strip()[-120:]}")
a, b = plistlib.loads(ours["Info.plist"].read_bytes()), plistlib.loads(ipa.read(prefix + "Info.plist"))
differ = {k for k in set(a) | set(b) if a.get(k) != b.get(k)}
check(differ <= {"CFBundleIdentifier", "CFBundleName", "CFBundleIcons", "CFBundleIcons~ipad", "CFBundleGetInfoString", "CFBundleVersion"}, f"Info.plist differs only in {sorted(differ)}")
sys.exit(bad != 0)
