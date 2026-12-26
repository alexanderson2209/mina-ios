#!/bin/bash
# Checks the picture filters on this Mac, or draws a picture of the game with each of them.
# usage: test_filters.sh [PICTURE.png COLUMNSxROWS WIDTHxHEIGHT OUT]   (a picture of the game stays out of the project)
set -euo pipefail
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
T=$(cd "$(dirname "$0")" && pwd)
xcrun -sdk macosx clang -fobjc-arc -Wall "$T/test_filters.m" "$T/../shim/overrides/AppKit_FilterShaders.m" -framework AppKit -framework Metal -o "$W/test_filters"
"$W/test_filters" "$@"
