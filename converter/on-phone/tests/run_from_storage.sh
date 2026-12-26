#!/bin/bash
# Runs an already converted game from an app's own storage instead of from inside the app, as a downloaded game would.
# The app gets its own bundle id, so its own empty save, and is removed at the end unless KEEP=1.
# usage: UDID= IDENTITY= PROFILE=<wildcard profile> run_from_storage.sh <converted.app> <bundle-id> [seconds=30]
set -euo pipefail
cd "$(dirname "$0")"
SRC=${1:?converted app}; BID=${2:?bundle id}; SECS=${3:-30}; : "${UDID:?}" "${IDENTITY:?}" "${PROFILE:?}"
EXE=$(plutil -extract CFBundleExecutable raw "$SRC/Info.plist"); ROOT=$(plutil -extract SHIMMacRoot raw "$SRC/Info.plist")
W="${W:-${T:-${TMPDIR:-/tmp}}/from-storage}"; APP="$W/$(basename "$SRC")"; GAME="$W/Game"
rm -rf "${W:?}"; mkdir -p "$APP" "$GAME"
# The app: everything except the game.
for f in "$SRC"/*; do case "$(basename "$f")" in "$EXE"|"$ROOT"|_CodeSignature|embedded.mobileprovision) ;; *) cp -cR "$f" "$APP/" ;; esac; done
plutil -replace CFBundleIdentifier -string "$BID" "$APP/Info.plist"
plutil -replace CFBundleDisplayName -string "Storage test" "$APP/Info.plist"
plutil -remove SHIMSteamCloud "$APP/Info.plist" 2>/dev/null || true
plutil -remove UIApplicationShortcutItems "$APP/Info.plist" 2>/dev/null || true
xcrun -sdk iphoneos clang -fobjc-arc -target arm64-apple-ios17.0 -Wall ../loader.m -framework Foundation -Wl,-rpath,@executable_path/Frameworks -o "$APP/$EXE"
# The game: what would be downloaded and converted on the phone.
cp -c "$SRC/$EXE" "$GAME/$EXE"; cp -cR "$SRC/$ROOT" "$GAME/$ROOT"
changes=(); while read -r lib; do changes+=(-change "$lib" "${lib/@executable_path/@loader_path}"); done < <(otool -L "$GAME/$EXE" | awk '$1 ~ /^@executable_path/ {print $1}')
[ ${#changes[@]} = 0 ] || install_name_tool "${changes[@]}" "$GAME/$EXE" 2>/dev/null
PYTHONPATH=../../tools python3 -c 'import sys, macho; macho.as_library(sys.argv[1])' "$GAME/$EXE"
codesign -f -s "$IDENTITY" "$GAME/$EXE" 2>/dev/null
cp "$PROFILE" "$APP/embedded.mobileprovision"
security cms -D -i "$PROFILE" 2>/dev/null | plutil -extract Entitlements xml1 -o "$W/ent.plist" -
TEAM=$(plutil -extract 'com\.apple\.developer\.team-identifier' raw "$W/ent.plist")
plutil -replace application-identifier -string "$TEAM.$BID" "$W/ent.plist"; plutil -remove keychain-access-groups "$W/ent.plist"
codesign -f -s "$IDENTITY" --entitlements "$W/ent.plist" "$APP" 2>/dev/null
echo "app $(du -sh "$APP" | cut -f1), game $(du -sh "$GAME" | cut -f1)"
[ -z "${BUILD_ONLY:-}" ] || exit 0
finish() { [ -n "${KEEP:-}" ] || xcrun devicectl device uninstall app "$BID" --device "$UDID" 2>&1 | grep -iE 'error|uninstalled' || true; }
trap finish EXIT
xcrun devicectl device install app --device "$UDID" "$APP" 2>&1 | grep -iE '^error|App installed' || true
xcrun devicectl device copy to --device "$UDID" --domain-type appDataContainer --domain-identifier "$BID" --source "$GAME" --destination "Library/Application Support/Game" 2>&1 | grep -iE '^error' || echo "game copied into the app's storage"
LOG="$W/console.log"
nohup xcrun devicectl device process launch --device "$UDID" --terminate-existing --console \
  --environment-variables "{\"MTL_HUD_ENABLED\": \"0\", \"SHIM_CLOUD\": \"off\"}" "$BID" > "$LOG" 2>&1 &
for _ in $(seq "$SECS"); do grep -qE 'terminated due to|exit code|ERROR: ' "$LOG" && break; /bin/sleep 1; done
[ -z "${SHOT:-}" ] || eval "$SHOT"
grep -E 'LOADER|SHIM bundle path|UIKit up|sceneDidBecome|STATS|terminated|exit code|ERROR|dyld' "$LOG" | cut -c1-260 | awk 'NR<=14 {print; next} {last[NR%4]=$0} END {for (i=NR+1;i<=NR+4;i++) if (last[i%4]) print last[i%4]}'
