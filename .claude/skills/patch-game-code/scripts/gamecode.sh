#!/bin/bash
# Reads the code of the user's own copy of the game, and tries out patches on a scratch copy.
# What it prints is the game's code: fine to read here, but it must not end up in the project (see CLAUDE.md).
# usage: gamecode.sh find REGEX               functions and variables by readable name
#        gamecode.sh fn NAME [lines]          one function's instructions (linker name, or a readable name that fits only one)
#        gamecode.sh uses NAME                who reads, writes or points to a variable
#        gamecode.sh calls NAME               who calls a function
#        gamecode.sh asm 'INSTRUCTION'        its 8 digits for a patch, e.g. asm 'mul w19, w8, w11'
#        gamecode.sh adrp REG ADDRESS AT      the digits for "adrp REG, page of ADDRESS" placed at AT
#        gamecode.sh try 'SYMBOL=OLD:NEW'...  applies patches to a scratch copy and shows before and after
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../scripts/lib.sh"
need_mac
load_env
app="$(find_game)" || die "Mina the Hollower.app not found. Set GAME_APP in .env"
exe="$app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")"
W="$BUILD_DIR/gamecode/$(shasum -a 256 "$exe" | cut -c1-12)"  # another version of the game gets its own folder
if [ ! -f "$W/ready" ]; then
  echo "First use with this version of the game: writing out its code (about half a minute)" >&2
  mkdir -p "$W"
  lipo -thin arm64 "$exe" -output "$W/bin" 2>/dev/null || cp "$exe" "$W/bin"
  nm "$W/bin" > "$W/nm" & otool -tV "$W/bin" > "$W/code" & wait
  awk 'NF == 3 {print $3}' "$W/nm" > "$W/raw"; c++filt < "$W/raw" | paste "$W/raw" - > "$W/names"
  touch "$W/ready"
fi

symbol() {  # the one linker name that fits $1
  if grep -qxF -- "$1" "$W/raw"; then printf '%s\n' "$1"; return; fi
  local hits; hits="$(awk -F '\t' -v n="$1" 'index($2, n)' "$W/names" | sort -u)"
  case "$(printf '%s' "$hits" | grep -c .)" in
    1) printf '%s\n' "$hits" | cut -f1 ;;
    0) die "nothing is called $1" ;;
    *) printf '%s\n' "$hits" | head -20 >&2; die "several names fit; use the one on the left" ;;
  esac
}
address() { awk -v n="$1" '$3 == n {print $1; exit}' "$W/nm"; }
body() { awk -v n="$2:" '$0 == n {on = 1; print; next} on && /^[^ \t0-9].*:$/ {exit} on {print}' "$1" | c++filt; }

case "${1:-}" in
  find) [ $# = 2 ] || die "usage: gamecode.sh find REGEX"
    awk -F '\t' 'NR == FNR {split($0, p, " "); if (!(p[3] in at)) {at[p[3]] = p[1]; kind[p[3]] = p[2]} next} {print at[$1], kind[$1], $1 "\t" $2}' "$W/nm" "$W/names" | grep -E -- "$2" | sort -u | head -"${MAX:-60}" ;;
  fn) [ $# -ge 2 ] || die "usage: gamecode.sh fn NAME [lines]"
    s="$(symbol "$2")"; body "$W/code" "$s" | sed -E 's/^0+//' | sed -n "1,${3:-400}p" ;;
  calls) [ $# = 2 ] || die "usage: gamecode.sh calls NAME"
    s="$(symbol "$2")"; c="$(printf '%s\n' "$s" | c++filt)"
    awk -v a="$s" -v b="$c" '/^[^ \t0-9].*:$/ {fn = $0; next} {t = $0; sub(/^[^\t]*\t(bl|b)\t/, "", t); if (t != $0 && (t == a || t == b || t == "\"" a "\"")) {split($0, p, "\t"); print fn, p[1]}}' "$W/code" | c++filt | sort | uniq -c | sort -rn | head -"${MAX:-60}" ;;
  uses) [ $# = 2 ] || die "usage: gamecode.sh uses NAME"
    s="$(symbol "$2")"; a="$(address "$s")"; [ -n "$a" ] || die "$s has no address"
    # A variable is reached in two steps: adrp loads its 4 KB page into a register, a later instruction adds the rest.
    awk -v page="$(printf '0x%x' $((0x$a & ~0xfff)))" -v off="$(printf '#0x%x' $((0x$a & 0xfff)))" '
      /^[^ \t0-9].*:$/ {fn = $0; split("", at); next}
      /\tadrp\t/ {split($0, p, "\t"); split(p[3], q, /[ ,;]+/); if (q[3] == page) at[q[1]] = NR; else delete at[q[1]]; next}
      {for (r in at) if (NR - at[r] < 400 && (index($0, "[" r ", " off "]") || $0 ~ ("\tadd\t[wx0-9]+, " r ", " off "( |$)"))) print fn, $0}' "$W/code" | c++filt | sed -E 's/ 0+/ /' | head -"${MAX:-60}"
    echo "(misses uses through a pointer kept elsewhere, and any more than 400 instructions after the adrp)" ;;
  asm) [ $# = 2 ] || die "usage: gamecode.sh asm 'INSTRUCTION'"
    t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
    printf '%s\n' "$2" | xcrun clang -arch arm64 -x assembler -c - -o "$t/o"
    otool -t "$t/o" | awk 'NR > 2 {for (i = 2; i <= NF; i++) printf "%s", $i} END {print ""}' ;;
  adrp) [ $# = 4 ] || die "usage: gamecode.sh adrp REG ADDRESS AT"
    arm_adrp "${2#x}" "$3" "$4"; echo ;;
  try) shift; [ $# -gt 0 ] || die "usage: gamecode.sh try 'SYMBOL=OLD:NEW'..."
    cp "$W/bin" "$W/try.bin"
    python3 -I - "$ROOT/converter/tools" "$W/try.bin" "$@" > "$W/changed" <<'PY' || { rm -f "$W/try.bin"; exit 1; }
import sys
sys.path.insert(0, sys.argv[1])
from convert_app import function_patch
from macho import patch_instruction
for spec in sys.argv[3:]:
    name, old, new = function_patch(spec)
    try: print(f"{patch_instruction(sys.argv[2], name, old, new):x} {len(new)} {name}")
    except ValueError as e: sys.exit(f"error: {e}")
PY
    otool -tV "$W/try.bin" > "$W/try.code"
    while read -r at count name; do
      echo "== $(printf '%s\n' "$name" | c++filt)"
      for f in code try.code; do
        [ $f = code ] && echo "before" || echo "after"
        body "$W/$f" "$name" | awk -F '\t' -v at="$at" -v n="$count" '{a = $1; sub(/^0+/, "", a)} a == at {left = n} left > 0 {print "  " a "\t" $2 "\t" $3; left--}'
      done
    done < "$W/changed"
    rm -f "$W/try.bin" "$W/try.code" "$W/changed" ;;
  *) sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# //'; exit 2 ;;
esac
