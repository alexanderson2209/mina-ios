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

# ARM code for "adrp xREG, page": loads the 4 KB page that holds ADDRESS, for an instruction placed at AT.
arm_adrp() { local pages=$((($2 >> 12) - ($3 >> 12))); printf '%08x' $((0x90000000 | (pages & 3) << 29 | (pages >> 2 & 0x7ffff) << 5 | $1)); }

# The game draws 256x144 at a whole-number size and stretches that until it touches two edges of the screen, which leaves
# bars above and below on an iPhone Duo or iPad.
# picture_filters prints the options for the CRT, HD and LCD filters: the size of the game's own picture, and what our library
# needs to take over the line "window border" in Options > Video (converter/shim/overrides/AppKit_Filters.m). No patches.
picture_filters() {
  local line=OptionsMenuControl
  printf -- '--filters 256x144 --game-variable filter-line=__ZTV31%s_WindowBorder --game-variable window=__ZN10ycRenderer12s_mainWindowE ' "$line"
  printf -- '--game-function filter-line-words=__ZN18%s17OnLanguageChangedEv --game-function filter-line-action=__ZN31%s_WindowBorder13ExecuteActionEj ' "$line" "$line"
  printf -- '--game-function set-text=__ZN18ycTextRenderObject7SetTextEPKcij --game-function update-text=__ZN18ycTextRenderObject6UpdateEf'
}

# picture_rows MOST prints the converter options that let it draw as many rows as fit the screen, up to MOST. Our library
# writes the number into the game's own variable (converter/shim/overrides/AppKit_Picture.m). Most of the game reads it
# there. Game::PreUpdate and Game::Render have sums with a built-in 144 instead: window height / 144 (times 2^37/144, then
# a shift) and scale * 144 (times 9, then 16). They now read the variable, which stays in w10 from the first sum to the second.
# The status bar and menus are laid out for 144 rows, so they move down to the bottom of the screen and the space goes to
# the world above. HUDCamera stores a vertical offset that is always 0; it now takes it from 8 bytes the game doesn't use,
# where our library puts it. The patch after that uses it: the sum that follows adds x * 0, now y * the offset.
# GameCamera::ApplyBounds keeps the camera between the room's upper and lower limit. With more rows, many rooms are smaller
# than the view, the limits swap places, and the room moved up and down with Mina. That patch centers such a room:
# clamp(y, low, high), but (low + high) / 2 if low > high. Other rooms are framed as before.
# BlackBorder::UpdateRender paints black strips along the four edges of the room, except while a room change is running. On a
# Mac the upper and lower ones are mostly out of view; with more rows they hid the world around a small room as soon as it
# settled. That patch leaves out those two. Left and right stay, because the picture is as wide as on a Mac.
# The last one makes the black bar behind the status bar see-through, so the world can fill the screen: Player's constructor
# leaves out a palette choice the bar doesn't need and stores a number in its color. Only the first byte of that number
# matters, as opacity. It's always between 0xbf and 0xc3, so about 75%. --crop-image leaves the bar only behind the items,
# the health and the numbers.
picture_rows() {
  local most="$1" rows=0x100e24f14 down=0x105063f00 divide by nop=d503201f
  [ "$most" = 144 ] && return
  divide=5291c72a72a71c6a9b0a7d29d365fd29
  by="b94f154a1aca0929$nop"  # ldr w10, [x10, #0xf14]; udiv w9, w9, w10; nop
  printf -- '--patch-function %s ' "__ZN4Game9PreUpdateEf=$divide:$(arm_adrp 10 $rows 0x1009a6674)$by" "__ZN4Game9PreUpdateEf=0b080d08531c6d14:1b0a7d14$nop" \
    "__ZN4Game6RenderEv=$divide:$(arm_adrp 10 $rows 0x1009aabb8)$by" "__ZN4Game6RenderEv=0b080d08531c6d08:1b0a7d08$nop" \
    "__ZN9HUDCamera6UpdateEv=f0001ce9fd478520fc034260:$(arm_adrp 9 $down 0x1009ba708)b94f01292906fe69" "__ZN9HUDCamera6UpdateEv=4f8590e4:4fa59244" \
    "__ZN10GameCamera11ApplyBoundsER6ycVec3Rf=1e204c811e20cc801e2220001e224c001e202020:1e2078421e2028811e2468401e2c10051e250821" \
    "__ZN11BlackBorder12UpdateRenderEv=540003ed:1400003d" \
    "__ZN6PlayerC2EP8ycEntityP17GameComponentDescP11PlayerSetup=97ddd51a:bd0136ac"
  printf -- '--picture 256x144-%s --game-variable rows=__ZN10ycRenderer14s_screenHeightE --game-variable rows-down=%s --crop-image 256x16:0-49,100-156x8,198-256 ' "$most" "$down"
}
