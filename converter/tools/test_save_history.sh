#!/bin/bash
# Checks on this Mac which copies the save history makes, keeps and removes, and going back to one.
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun clang -fobjc-arc -Wall -Werror -fsanitize=address,undefined -I ../shim/overrides -o "$out/test" \
  test_save_history.m ../shim/overrides/AppKit_SaveHistoryCore.m ../shim/overrides/AppKit_SteamCloudCore.m -framework Foundation -framework Security -lz
"$out/test" "$out"
