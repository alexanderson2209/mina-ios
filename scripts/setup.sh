#!/bin/bash
# Downloads the converter and the reference code at the versions in docs/sources.md.
# Safe to run again: anything already there is left alone.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

# fetch <folder> <url> <commit> [only this subfolder]
fetch() {
  local dir="$1" url="$2" sha="$3" sub="${4:-}" got
  rm -rf "$dir.partial"; mkdir -p "$dir.partial"
  git -C "$dir.partial" init -q
  git -C "$dir.partial" remote add origin "$url"
  if [ -n "$sub" ]; then
    git -C "$dir.partial" sparse-checkout set "$sub"
    git -C "$dir.partial" fetch -q --depth 1 --filter=blob:none origin "$sha"
  else
    git -C "$dir.partial" fetch -q --depth 1 origin "$sha"
  fi
  git -C "$dir.partial" -c advice.detachedHead=false checkout -q FETCH_HEAD
  got="$(git -C "$dir.partial" rev-parse HEAD)"
  [ "$got" = "$sha" ] || die "$url gave $got, expected $sha"
  mv "$dir.partial" "$dir"
}

if [ -d "$ROOT/converter" ]; then
  echo "converter/ is already here"
else
  echo "converter/ from macos-on-ios"
  url=https://github.com/zorrobyte/macos-on-ios-public
  sha=c2562a333d4de4c08da4ceb4a4f1485bddb84e04
  fetch "$ROOT/converter" "$url" "$sha"
  # Ours to edit from here on, so it's tracked by this project's git.
  rm -rf "$ROOT/converter/.git"
  printf '%s\n%s\n' "$url" "$sha" > "$ROOT/converter/UPSTREAM.txt"
fi

mkdir -p "$ROOT/reference"
ref() {
  if [ -d "$ROOT/reference/$1" ]; then echo "reference/$1 is already here"; return; fi
  echo "reference/$1"
  fetch "$ROOT/reference/$1" "$2" "$3" "${4:-}"
}
ref hades2-ios     https://github.com/Neeeser/hades2-ios           7b6a868e31e0b6ffc4a8aecf8dd6479906e17692
ref mina-recomp    https://github.com/HenryKun55/mina-recomp       5d54a952d4db6ae93b263fd7491af186fbba6782
ref SDL2           https://github.com/libsdl-org/SDL               5d249570393f7a37e037abf22cd6012a4cc56a71
ref PortMaster-New https://github.com/PortsMaster/PortMaster-New   5b5463bcd5089e12dd44922de8a2c34b37bf37c5 ports/mina

[ -f "$ROOT/.env" ] || { cp "$ROOT/env.example" "$ROOT/.env"; echo "Created .env. Fill it in."; }
echo "Done."
