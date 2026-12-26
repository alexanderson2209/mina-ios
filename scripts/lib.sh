# Shared by the other scripts. Written for macOS's built-in bash 3.2.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$HOME/Library/Caches/mina-ios}"
STEAM_APP="$HOME/Library/Application Support/Steam/steamapps/common/Mina the Hollower/Mina the Hollower.app"

# Values already set in the shell win over .env.
load_env() {
  local k line
  [ -f "$ROOT/.env" ] || return 0
  for k in UDID TEAM IDENTITY BUNDLE_ID GAME_APP ENTITLEMENTS; do
    if [ -z "${!k:-}" ]; then
      # shellcheck source=/dev/null
      line="$(. "$ROOT/.env" >/dev/null 2>&1; printf '%s' "${!k:-}")"
      export "$k=$line"
    fi
  done
}

# Prints the path of the Mac app, or fails. Steam also makes a shortcut app with
# the same name in ~/Applications; it has no game data, so it's skipped.
find_game() {
  local p
  for p in "${GAME_APP:-}" "$STEAM_APP" "/Applications/Mina the Hollower.app" "$HOME/Applications/Mina the Hollower.app"; do
    if [ -n "$p" ] && [ -f "$p/Contents/Info.plist" ] && [ -d "$p/Contents/Resources/data" ]; then printf '%s\n' "$p"; return 0; fi
  done
  return 1
}

# True once a setting in .env has a real value instead of the example one.
is_set() {
  case "${!1:-}" in
    ""|*XXXXXXXXXX*|com.example.*) return 1 ;;
  esac
}

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
need_mac() { [ "$(uname -s)" = Darwin ] || die "this has to run on the Mac"; }

# The game draws 256x144 and scales it up by a whole number, which leaves bars above and below on an
# iPhone Duo. picture_height ROWS prints the converter options that change the 144; 180 is the shape
# of the Duo's open screen. The number is in main() (what the cameras see), InitSystem() (the
# smallest window), and as sums in Game: window height / 144 (times 2^37/144, then a shift) and
# scale * 144 (times 9, then 16), which become / ROWS and * ROWS. The status bar and menus are still laid
# out for 144 rows, so they move down to the bottom of the screen and the space goes to the world above.
arm_mov() { printf '%08x' $((0x52800000 | ($2 & 0xffff) << 5 | $1)); }                                  # mov w$1, #$2
arm_load() { arm_mov "$1" "$2"; printf '%08x' $((0x72a00000 | ($2 >> 16) << 5 | $1)); }                 # any 32-bit $2
picture_height() {
  local rows="$1" min divide down
  [ "$rows" = 144 ] && return
  min="$(arm_mov 8 144):$(arm_mov 8 "$rows")"
  divide="$(arm_load 10 $((0x38e38e39))):$(arm_load 10 $((((1 << 37) + rows - 1) / rows)))"
  # HUDCamera: put -(ROWS - 144) / ROWS where it stores a vertical offset of 0 (and a depth offset of
  # -0.0001, now 0), and use it: the sum after it adds x * 0, now y * the offset. Only the top half of the number, a float, fits in one instruction.
  down="$(python3 -I -c 'import struct, sys; r = int(sys.argv[1]); print(round(struct.unpack("<I", struct.pack("<f", (144 - r) / r))[0] / 65536))' "$rows")"
  printf -- '--patch-function %s ' "_main=$min" "__ZN12ycGameThread10InitSystemENS_6SystemE=$min" \
    "__ZN4Game9PreUpdateEf=$divide" "__ZN4Game9PreUpdateEf=0b080d08531c6d14:$(arm_mov 20 "$rows")1b147d14" \
    "__ZN4Game6RenderEv=$divide" "__ZN4Game6RenderEv=0b080d08531c6d08:$(arm_mov 10 "$rows")1b0a7d08" \
    "__ZN9HUDCamera6UpdateEv=f0001ce9fd478520fc034260:$(printf '%08x' $((0x52a00009 | down << 5)))b9003669b9003a7f" \
    "__ZN9HUDCamera6UpdateEv=4f8590e4:4fa59244"
}
