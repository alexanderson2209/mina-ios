#!/bin/bash
# Reports what your copy of the game contains, in reports/game.txt. Reads only.
set -u
. "$(dirname "$0")/lib.sh"
need_mac
load_env

app="$(find_game)" || die "Mina the Hollower.app not found. Set GAME_APP in .env"
plist="$app/Contents/Info.plist"
exe="$app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
[ -f "$exe" ] || die "no program at $exe"
mkdir -p "$ROOT/reports"
out="$ROOT/reports/game.txt"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

xcrun dyld_info -arch arm64 -imports "$exe" > "$tmp/imports" 2>/dev/null || true
strings -a -arch arm64 "$exe" > "$tmp/strings" 2>/dev/null || true
nm -arch arm64 "$exe" > "$tmp/symbols" 2>/dev/null || true

report() {
  echo "Mina the Hollower, $(date '+%Y-%m-%d %H:%M')"
  echo
  echo "== App"
  echo "path: $app"
  for k in CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion LSApplicationCategoryType NSPrincipalClass NSMainNibFile NSHighResolutionCapable; do
    echo "$k: $(plutil -extract "$k" raw "$plist" 2>/dev/null || echo '(not set)')"
  done
  echo
  echo "== Program"
  echo "size: $(stat -f %z "$exe")"
  echo "sha256: $(shasum -a 256 "$exe" | cut -d' ' -f1)"
  echo "architectures: $(lipo -archs "$exe")"
  xcrun vtool -arch arm64 -show-build "$exe" 2>/dev/null | grep -E 'platform|minos|sdk'
  echo "symbols: $(wc -l < "$tmp/symbols" | tr -d ' ')"
  echo
  echo "== Libraries it links"
  otool -arch arm64 -L "$exe" | tail -n +2
  echo
  echo "== Everything else that is code"
  find "$app/Contents" -type f \( -name '*.dylib' -o -path '*.framework/*' \) -exec sh -c 'a=$(lipo -archs "$1" 2>/dev/null) && echo "$a  $1"' _ {} \;
  echo
  echo "== SDL2 version hints"
  grep -E 'SDL-[0-9a-z]|SDL-release|libsdl-org|hg\.libsdl' "$tmp/strings" | sort -u | head -10
  echo
  echo "== Steam functions used"
  grep -oE '_Steam[A-Za-z_]+' "$tmp/imports" | sort -u
  echo
  echo "== Imports per library"
  grep -oE '\(from [^)]+\)' "$tmp/imports" | sort | uniq -c | sort -rn
  echo
  echo "== Audio imports (gap 1)"
  grep -oE '_Audio[A-Za-z]+' "$tmp/imports" | sort -u
  echo
  echo "== Memory leak function (gap 6)"
  grep '__ZN11ycGpuBuffer6UploadEPv' "$tmp/symbols" || echo "(not found)"
  echo
  echo "== Data"
  du -sh "$app/Contents/Resources" | cut -f1
  ls -l "$app/Contents/Resources/data/shaders.pak.yc" 2>/dev/null || echo "(no shaders.pak.yc)"
  echo
  echo "== Calls iOS doesn't have"
  if [ -f "$ROOT/converter/tools/gap.py" ]; then python3 -I "$ROOT/converter/tools/gap.py" "$exe" 2>&1
  else echo "(run scripts/setup.sh first)"; fi
}

report > "$out" 2>&1
sed -n '1,/^== Libraries/p' "$out" | sed '$d'
echo "Full report: reports/game.txt"
