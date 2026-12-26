#!/bin/bash
# Checks the Mac, Xcode, phone and game. Changes nothing.
set -u
. "$(dirname "$0")/lib.sh"
need_mac
load_env

bad=0
ok()   { printf '  ok    %s\n' "$*"; }
warn() { printf '  note  %s\n' "$*"; }
miss() { printf '  FIX   %s\n' "$*"; bad=$((bad + 1)); }

echo "Mac"
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then ok "Apple silicon, macOS $(sw_vers -productVersion)"
else miss "This needs an Apple silicon Mac (M1 or newer)"; fi
free_gb=$(df -g "$HOME" | awk 'NR==2 {print $4}')
if [ "${free_gb:-0}" -ge 5 ]; then ok "$free_gb GB free"; else miss "Only ${free_gb:-0} GB free; allow 5"; fi
case "$ROOT" in
  *"/Library/Mobile Documents/"*) miss "This folder is in iCloud Drive. Move it, for example to ~/Developer" ;;
esac

echo "Xcode"
dev="$(xcode-select -p 2>/dev/null)"
case "$dev" in
  "") miss "Xcode isn't installed. Get it from the App Store" ;;
  *CommandLineTools*) miss "Only the command line tools are active. Install Xcode, then: sudo xcode-select -s /Applications/Xcode.app" ;;
  *) ok "$(xcodebuild -version 2>/dev/null | head -1) at $dev"
     if sdk="$(xcrun --sdk iphoneos --show-sdk-version 2>/dev/null)" && [ -n "$sdk" ]; then ok "iOS SDK $sdk"
     else miss "No iOS SDK. In Xcode: Settings, Components, iOS"; fi ;;
esac
if command -v xcodegen >/dev/null; then ok "xcodegen"; else miss "xcodegen is missing: brew install xcodegen"; fi
if command -v python3 >/dev/null; then ok "$(python3 --version 2>&1)"; else miss "python3 is missing: xcode-select --install"; fi

echo "Signing"
ids="$(security find-identity -v -p codesigning 2>/dev/null | grep 'Apple Development' || true)"
if [ -n "$ids" ]; then ok "certificates found:"; printf '%s\n' "$ids" | sed 's/^/          /'
else miss "No Apple Development certificate. In Xcode: Settings, Accounts, Manage Certificates, +"; fi

echo "Device"
if devs="$(xcrun devicectl list devices 2>/dev/null)" && printf '%s\n' "$devs" | grep -qE 'iPhone|iPad'; then
  printf '%s\n' "$devs" | sed 's/^/        /'
else miss "No iPhone or iPad found. Connect it by USB, unlock it, tap Trust, and turn on Developer Mode in Settings, Privacy & Security"; fi

echo "Settings (.env)"
if [ ! -f "$ROOT/.env" ]; then miss "No .env yet: cp env.example .env"; fi
for k in UDID TEAM IDENTITY BUNDLE_ID; do
  if is_set "$k"; then ok "$k"; else miss "$k isn't set"; fi
done

echo "Game"
if app="$(find_game)"; then
  ok "$app"
  exe="$app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist" 2>/dev/null)"
  case " $(lipo -archs "$exe" 2>/dev/null) " in
    *" arm64 "*) ok "has arm64 code" ;;
    *) miss "No arm64 code in $exe" ;;
  esac
else miss "Mina the Hollower.app not found. Install it, or set GAME_APP in .env"; fi
if pgrep -x steam_osx >/dev/null 2>&1; then
  warn "Steam is running. Quit it and open the game from Finder to see whether it starts on its own"
fi

echo
if [ "$bad" -eq 0 ]; then echo "Ready."; else echo "$bad to fix."; exit 1; fi
