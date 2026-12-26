#!/bin/bash
# Will the iPhone run code that was put on it after the app was installed? That's what a downloadable version of a
# converted game depends on. Installs a small app without a window, runs it twice and removes it again.
# usage: UDID=<device> IDENTITY=<signing identity> PROFILE=<wildcard .mobileprovision> test_signing.sh <bundle-id>
set -euo pipefail
cd "$(dirname "$0")"
BID=${1:?bundle id}; : "${UDID:?}" "${IDENTITY:?}" "${PROFILE:?}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
APP="$W/SignTest.app"; mkdir -p "$APP" "$W/files"
cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SignTest</string><key>CFBundleIdentifier</key><string>$BID</string>
<key>CFBundleName</key><string>SignTest</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>17.0</string><key>LSRequiresIPhoneOS</key><true/>
<key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array><key>UIDeviceFamily</key><array><integer>1</integer></array>
</dict></plist>
PLIST
ios=(xcrun -sdk iphoneos clang++ -target arm64-apple-ios17.0 -Wall)
xcrun -sdk iphoneos clang -target arm64-apple-ios17.0 -Wall -fobjc-arc test_signing.m -framework Foundation -o "$APP/SignTest"
"${ios[@]}" -std=c++17 -dynamiclib test_signing_payload.cpp -o "$W/files/unsigned.dylib" -Wl,-no_adhoc_codesign
for f in signed adhoc changed; do cp "$W/files/unsigned.dylib" "$W/files/$f.dylib"; done
xcrun -sdk macosx clang++ -target arm64-apple-macos14.0 -std=c++17 -DPROGRAM test_signing_payload.cpp -o "$W/files/program"
xcrun vtool -set-build-version ios 17.0 27.1 -replace -output "$W/files/program" "$W/files/program" 2>/dev/null
python3 -c 'import sys, macho; macho.as_library(sys.argv[1])' "$W/files/program"
codesign -f -s "$IDENTITY" "$W/files/signed.dylib" "$W/files/changed.dylib" "$W/files/program" 2>/dev/null
codesign -f -s - "$W/files/adhoc.dylib" 2>/dev/null
python3 -I - "$W/files/changed.dylib" <<'PY'
import sys
p = sys.argv[1]; b = bytearray(open(p, "rb").read()); i = b.index(b"constructor"); b[i] ^= 1; open(p, "wb").write(b)
PY
cp "$PROFILE" "$APP/embedded.mobileprovision"
security cms -D -i "$PROFILE" 2>/dev/null | plutil -extract Entitlements xml1 -o "$W/ent.plist" -
TEAM=$(plutil -extract 'com\.apple\.developer\.team-identifier' raw "$W/ent.plist")
plutil -replace application-identifier -string "$TEAM.$BID" "$W/ent.plist"; plutil -remove keychain-access-groups "$W/ent.plist"
codesign -f -s "$IDENTITY" --entitlements "$W/ent.plist" "$APP" 2>/dev/null
[ -z "${BUILD_ONLY:-}" ] || { cp -R "$W/files" "$APP" "$BUILD_ONLY/"; exit; }
dev() { xcrun devicectl device "$@" --device "$UDID"; }
dev install app "$APP" 2>&1 | grep -iE '^error|App installed' || true
trap 'dev uninstall app "$BID" 2>&1 | grep -iE "error|uninstalled" || true; rm -rf "$W"' EXIT
for f in "$W"/files/*; do
  dev copy to --domain-type appDataContainer --domain-identifier "$BID" --source "$f" --destination "Documents/$(basename "$f")" 2>&1 | grep -i '^error' || true
done
for args in "" changed; do
  # Everything after the bundle id goes to the app.
  xcrun devicectl device process launch --device "$UDID" --terminate-existing --console "$BID" $args 2>&1 | grep -E '^(RUNS|REFUSED|WRONG|DONE|  Mac)|terminated due|exit code|ERROR' || true
done
