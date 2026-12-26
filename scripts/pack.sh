#!/bin/bash
# Packs ipa/make_ipa.py with what it needs, for people without this project: our libraries, ready-made, and the list of
# changes to the game's program files. Contains nothing from the game itself. Needs this Mac's copy of the game and Xcode.
# usage: scripts/pack.sh        writes mina-ipa.zip to ~/Library/Caches/mina-ios, and Mina.ipa made with it.
# Fails if that isn't the same app as the converter's own.
set -euo pipefail
. "$(dirname "$0")/lib.sh"
need_mac
load_env
app="$(find_game)" || die "Mina the Hollower.app not found. Set GAME_APP in .env"
export UDID TEAM IDENTITY T="$BUILD_DIR"
# The same options as the version that scripts/run.sh installs.
eval "$(sed -n '/^leak=/p;/^notice=/p;/^export CONVERT_ARGS=/p' "$ROOT/scripts/run.sh")"
work="$T/pack"; out="$work/mina-ipa"; zip="$T/mina-ipa.zip"
mkdir -p "$work"
(cd "$ROOT/converter/tools" && python3 -I -u convert_app.py "$app" "$work/$(basename "$app")" "$BUNDLE_ID" \
  --profile "$T/profiles/$BUNDLE_ID.mobileprovision" $CONVERT_ARGS --no-metal-hud --recipe "$work/recipe.plist" | tail -1)
rm -rf "$out" "$zip"
mkdir -p "$out/parts/Frameworks"
cp "$ROOT/ipa/make_ipa.py" "$ROOT/ipa/README.txt" "$out/"
cp "$ROOT/LICENSE" "$out/LICENSE.txt"
cp "$ROOT/converter/LICENSE" "$out/LICENSE-macos-on-ios.txt"
cp "$ROOT/converter/LICENSE-hades2-ios.txt" "$out/"  # the Steam Cloud and audio libraries adapt its code
cp "$ROOT/converter/tools/macho.py" "$out/parts/"
cp "$work/$(basename "$app")/Frameworks/"*.dylib "$out/parts/Frameworks/"
codesign -f -s - "$out/parts/Frameworks/"*.dylib 2>/dev/null  # takes the signer's name out
python3 -I "$ROOT/ipa/pack.py" "$app" "$work/$(basename "$app")" "$work/recipe.plist" "$out"
(cd "$work" && zip -qrX "$zip" mina-ipa)
rm -rf "$work/try" && mkdir "$work/try"
unzip -q "$zip" -d "$work/try"  # from here on, what someone else would do
python3 -I "$work/try/mina-ipa/make_ipa.py" "$app" -o "$T/Mina.ipa" > "$work/log.txt" || { cat "$work/log.txt"; rm -f "$zip"; exit 1; }
python3 -I "$ROOT/ipa/compare.py" "$T/Mina.ipa" "$work/$(basename "$app")" > "$work/log.txt" || { grep -v '^ok' "$work/log.txt"; rm -f "$zip"; die "Not packed: the app differs from the converter's"; }
rm -rf "$work"
echo "Same as the converter's app: $T/Mina.ipa"
echo "Packed: $zip ($(du -h "$zip" | cut -f1 | tr -d ' '))"
