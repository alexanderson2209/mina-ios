"""Writes parts/recipe.plist and parts/Info.plist for make_ipa.py; run by scripts/pack.sh.
usage: pack.py <Mac app> <app made by convert_app.py> <recipe from convert_app.py> <output folder>"""
import hashlib
import plistlib
import re
import sys
import tempfile
from pathlib import Path

mac, done, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[4])
sys.path.insert(0, str(out))
sys.dont_write_bytecode = True
import make_ipa  # noqa: E402

recipe = plistlib.loads(Path(sys.argv[3]).read_bytes())
plist = plistlib.loads((mac / "Contents/Info.plist").read_bytes())
programs = {f["path"] for f in recipe["files"]}
# The game's other files, by name, size and checksum, to notice an incomplete copy. The converter leaves these two out as well.
skip = {"Contents/Info.plist"} | {str(p.relative_to(mac)) for p in (mac / "Contents/_CodeSignature").rglob("*")}
recipe["contents"] = {str(p.relative_to(mac)): {"size": p.stat().st_size, "sha256": hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(mac.rglob("*"))
                      if p.is_file() and not p.name.startswith(("._", ".DS_Store")) and str(p.relative_to(mac)) not in skip | programs}
manifest = (mac.parent.parent.parent / f"appmanifest_{make_ipa.STEAM_APP}.acf").read_text(encoding="utf-8")
recipe["manifest"] = re.search(rf'"{make_ipa.STEAM_DEPOT}"\s*{{\s*"manifest"\s+"(\d+)"', manifest)[1]
build = re.search(r'"buildid"\s+"(\d+)"', manifest)[1]
recipe["version"] = f"{plist.get('CFBundleShortVersionString', '?')}, Steam build {build}"
name = plist["CFBundleIconFile"]
recipe["icon"] = "Contents/Resources/" + (name if name.endswith(".icns") else name + ".icns")
recipe["background"] = "4494a5"
recipe["icons"] = {"AppIcon60x60@2x.png": 120, "AppIcon60x60@3x.png": 180, "AppIcon76x76@2x~ipad.png": 152, "AppIcon83.5x83.5@2x~ipad.png": 167}
# What the program files have to look like in the end, wherever this runs.
with tempfile.TemporaryDirectory() as work:
    for path, data in make_ipa.converted(mac, dict(recipe, packing=True), Path(work)).items():
        next(f for f in recipe["files"] if f["path"] == path)["result"] = hashlib.sha256(data).hexdigest()
(out / "parts/recipe.plist").write_bytes(plistlib.dumps(recipe))

info = plistlib.loads((done / "Info.plist").read_bytes())
info.pop("CFBundleGetInfoString", None)
phone, pad = ["AppIcon60x60"], ["AppIcon60x60", "AppIcon76x76", "AppIcon83.5x83.5"]
info.update(CFBundleIdentifier="local.mina-ios", CFBundleName="Mina", CFBundleVersion="1",
            CFBundleIcons={"CFBundlePrimaryIcon": {"CFBundleIconFiles": phone}}, **{"CFBundleIcons~ipad": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": pad}}})
(out / "parts/Info.plist").write_bytes(plistlib.dumps(info))
