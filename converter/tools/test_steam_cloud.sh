#!/bin/bash
# Checks the Steam Cloud sync rules on this Mac against a made-up Steam Cloud. Uses no account.
# --steam also asks the real Steam for its server list and an unapproved sign-in link, to check the messages.
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun clang -fobjc-arc -Wall -Werror -fsanitize=address,undefined -I ../shim/overrides -o "$out/test" \
  test_steam_cloud.m ../shim/overrides/AppKit_SteamCloudCore.m -framework Foundation -framework Security -lz
"$out/test" "$out" "$@"
