#!/bin/bash
# Converts the game, installs it, launches it and saves the log.
# usage: scripts/run.sh [seconds to watch, default 30]
#   SKIP_CONVERT=1 relaunches the last build. CONVERT_ARGS passes options to convert_app.py.
#   HUD=1 shows Apple's performance numbers. RESIZE_TEST=1 changes the game's size every 4 seconds, RESIZE_TEST=2556x1179 once, to that many pixels.
#   PAD_TEST="a@10,down@14" presses controller buttons at those seconds. ROWS=144 is the game's own picture height.
#   FPS_TEST=120 stands in for the game's Max FPS setting. BACKGROUND_TEST=1 keeps the app awake after it's left, for its log.
#   LAG_TEST=1 can time button presses, see converter/shim/overrides/IOKit_LagTest.m. Use it with SAVE=copy PAD_TEST=live.
#   SAVE=copy lets the game use a throwaway copy of the save, so tests can play without changing the real one.
#   SAVES=restore opens the list of older saves at the start, SAVES=restore:2 restores the third row. SAVES=off makes no copies.
#   CLOUD=off skips Steam Cloud, as the two tests above do; CLOUD=skip only its check before the game. CLOUD=tap:1 taps "Not now".
set -euo pipefail
. "$(dirname "$0")/lib.sh"
need_mac
load_env
secs="${1:-30}"

[ -d "$ROOT/converter" ] || die "run scripts/setup.sh first"
for k in UDID TEAM IDENTITY BUNDLE_ID; do is_set "$k" || die "$k isn't set in .env"; done
app="$(find_game)" || die "Mina the Hollower.app not found. Set GAME_APP in .env"

export UDID TEAM IDENTITY
export T="$BUILD_DIR"
# The game never reuses or frees some graphics upload buffers (gap 6). This removes the branch that
# keeps them, so all are freed after use. A game update that changes the function stops the build.
leak="__ZN11ycGpuBuffer6UploadEPv=370800e8:d503201f"
# "Steam Not Found" at every start. The game has already switched to local saves and noted the message as
# shown; this goes on to where closing it leads. Steam is still reported as missing.
notice="__ZN20MessagePromptManager6UpdateEf=321f0108f0026129b90d5128b0026148:321f0108f0026129b90d512814000075"
# 4494a5 is the teal of the game's menu frames; Mina's black outline disappears on black.
export CONVERT_ARGS="--touch-controls --steam-cloud ../../scripts/steam-cloud.json --save-history ../../scripts/steam-cloud.json --icon-background 4494a5 --patch-function $leak --patch-function $notice $(picture_rows "${ROWS:-196}") --game-variable fps=__ZN12_GLOBAL__N_111s_targetFPSE $(picture_filters) ${CONVERT_ARGS:-}"
[ -n "${HUD:-}" ] || CONVERT_ARGS="$CONVERT_ARGS --no-metal-hud"
mkdir -p "$T" "$ROOT/logs"
[ -z "${PAD_TEST:-}${RESIZE_TEST:-}" ] || CLOUD="${CLOUD:-off}"
if [ "${SAVE:-}" = copy ]; then CLOUD=off; export SAVE_TEST="Library/Application Support/Yacht Club Games"; fi
export CLOUD="${CLOUD:-}" SAVES="${SAVES:-}"

profile="$T/profiles/$BUNDLE_ID.mobileprovision"
ents=()
for e in ${ENTITLEMENTS:-}; do
  ents+=("$e")
  CONVERT_ARGS="$CONVERT_ARGS --entitlement $e"
done
if [ ! -f "$profile" ]; then
  echo "Getting a signing profile from Apple through Xcode"
  "$ROOT/converter/tools/make_profile.sh" "$BUNDLE_ID" ${ents[@]+"${ents[@]}"}
fi
echo "Profile: $profile"

# So a failed build can't be mistaken for a new run.
rm -f "$T/$BUNDLE_ID.console.log"
log="$ROOT/logs/$(date '+%Y%m%d-%H%M%S').log"
status=0
"$ROOT/converter/tools/run_app.sh" "$app" "$BUNDLE_ID" "$secs" || status=$?
# The converter's full console log; what it prints above is trimmed.
if [ -f "$T/$BUNDLE_ID.console.log" ]; then
  cp "$T/$BUNDLE_ID.console.log" "$log"
  echo
  echo "Log: logs/$(basename "$log")"
  echo "Not implemented (first 20):"
  grep -oE 'SHIM (MISSING|STUB) .*' "$log" | sort -u | head -20 || true
fi
exit "$status"
