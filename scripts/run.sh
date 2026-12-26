#!/bin/bash
# Converts the game, installs it, launches it and saves the log.
# usage: scripts/run.sh [seconds to watch, default 30]
#   SKIP_CONVERT=1 relaunches the last build. CONVERT_ARGS passes options to convert_app.py.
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
export CONVERT_ARGS="${CONVERT_ARGS:-}"
mkdir -p "$T" "$ROOT/logs"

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
