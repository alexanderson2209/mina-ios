#!/bin/bash
# Convert a Mac app, install it on the iPad, launch it and print its console.
# usage: UDID=<device> run_app.sh <Mac.app> <bundle-id> [seconds=10]   (SKIP_CONVERT=1 reuses the last build)
# RESIZE_TEST=1 changes the app's size every 4 seconds, to check memory (AppKit.m).
# PAD_TEST="a@10,down@14" presses controller buttons at those seconds (IOKit_Controller.m).
# FPS_TEST=120 stands in for the game's frame rate setting. BACKGROUND_TEST=1 keeps the app awake after it's left.
# LAG_TEST=1 can time a button press until the changed picture is shown (IOKit_LagTest.m).
# SAVES=restore opens the list of older saves at the start, SAVES=restore:2 restores the third, SAVES=off makes no copies (AppKit_SaveHistory.m).
# SAVE_TEST="Library/Application Support/<maker>" lets the game use a copy of that folder (libSystem.m).
# The launch returns as soon as the app exits, or after <seconds>.
set -eo pipefail
cd "$(dirname "$0")"
MAC_APP=$1; BID=$2; SECS=${3:-10}
UDID=${UDID:?set UDID (xcrun devicectl list devices)}
T=${T:-${TMPDIR:-/tmp/}macos-on-ios}
OUT=$T/$BID/$(basename "$MAC_APP")
PROFILE=${PROFILE:-$T/profiles/$BID.mobileprovision}  # tools/make_profile.sh <bundle-id> makes it
if [ -z "$SKIP_CONVERT" ]; then  # (not "a || b": set -e ignores failures there)
  python3 -I -u convert_app.py "$MAC_APP" "$OUT" "$BID" --profile "$PROFILE" $CONVERT_ARGS | tail -3
fi
xcrun devicectl device install app --device "$UDID" "$OUT" 2>&1 | grep -iE '^error|App installed' || true
# The console stream stays attached in the background (stopping it can take the app down);
# we wait until the app exits or <seconds> pass, then print what it logged so far.
LOG="$T/$BID.console.log"
case " $CONVERT_ARGS " in *" --no-metal-hud "*) hud=0 ;; *) hud=1 ;; esac
nohup xcrun devicectl device process launch --device "$UDID" --terminate-existing --console \
  --environment-variables "{\"MTL_HUD_ENABLED\": \"$hud\", \"SHIM_RESIZE_TEST\": \"${RESIZE_TEST:-}\", \"SHIM_PAD_TEST\": \"${PAD_TEST:-}\", \"SHIM_CLOUD\": \"${CLOUD:-}\", \"SHIM_SAVES\": \"${SAVES:-}\", \"SHIM_FPS_TEST\": \"${FPS_TEST:-}\", \"SHIM_FILTER_TEST\": \"${FILTER_TEST:-}\", \"SHIM_LAG_TEST\": \"${LAG_TEST:-}\", \"SHIM_BACKGROUND_TEST\": \"${BACKGROUND_TEST:-}\", \"SHIM_SAVE_TEST\": \"${SAVE_TEST:-}\"}" "$BID" > "$LOG" 2>&1 &
for _ in $(seq "$SECS"); do grep -qE 'terminated due to|exit code|ERROR: ' "$LOG" && break; /bin/sleep 1; done
grep -vE '^\s*•|^$|Waiting for the application' "$LOG" | cut -c1-300 | head -"${LINES_MAX:-60}"
grep -q 'terminated due to signal' "$LOG" && python3 -I crash.py "$(plutil -extract CFBundleExecutable raw "$OUT/Info.plist")" "$UDID" || true
