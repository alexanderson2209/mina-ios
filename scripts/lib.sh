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
