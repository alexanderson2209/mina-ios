#!/bin/bash
# Everyday jobs on the connected iPhone. Reads .env. Changes nothing on the phone, except that press sends a button.
# usage: phone.sh status              is the phone connected, does the game run, which screen is on
#        phone.sh backup [label]      copies the save to backups/ and compares it with the newest backup
#        phone.sh pull PATH DEST      copies a file or folder out of the app, e.g. "Documents" /some/folder
#        phone.sh shot FILE.png       picture of the screen in use; only while the game runs
#        phone.sh press BUTTON...     game buttons, needs a run started with PAD_TEST=live
#        phone.sh hold SECONDS BUTTON...  the same, kept down together, e.g. to walk
#        phone.sh stats [LOG]         frame rate, memory and heat from the newest log, or from LOG
set -euo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../scripts/lib.sh"
need_mac
load_env
is_set UDID && is_set BUNDLE_ID || die "UDID and BUNDLE_ID have to be set in .env"
saves="Library/Application Support/Yacht Club Games/Mina the Hollower"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

once() { xcrun devicectl device "$@" --device "$UDID" --quiet --json-output "$tmp/out.json" >"$tmp/say" 2>&1 </dev/null; }
ask() { once "$@" || { sleep 2; once "$@"; }; }  # the connection sometimes fails and then works
json() { python3 -I -c "import json, sys; r = json.load(open(sys.argv[1]))['result']; $1" "$tmp/out.json"; }
game_pid() {
  ask info processes || die "can't reach the iPhone: $(grep -m1 -i error "$tmp/say" || echo 'is it unlocked and connected?')"
  json "print(next((p['processIdentifier'] for p in r['runningProcesses'] if p.get('executable', '').endswith('/MinaTheHollower')), ''))"
}
pull() { ask copy from --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" --source "$1" --destination "$2" || die "couldn't copy $1: $(grep -m1 -i error "$tmp/say")"; }
screen() { ask info displays || die "can't ask for the screens"; json "d = next(d for d in r['displays'] if d['active']); print(d['uniqueId'], 'x'.join(map(str, d['bounds'][1])), d['backlightState'])"; }

case "${1:-}" in
  status)
    pid="$(game_pid)"; read -r _ size light < <(screen)
    echo "iPhone: connected. Screen in use: $size, light $light"
    [ -n "$pid" ] && echo "Game: running (process $pid)" || echo "Game: not running" ;;
  backup)
    pid="$(game_pid)"
    [ -z "$pid" ] || echo "note: the game is running and may be saving right now; a backup with the game closed is safer"
    last=""
    while IFS= read -r d; do last="$(find "$d" -name saveData.yc | head -1)"; [ -z "$last" ] || break; done < <(ls -td "$ROOT"/backups/*/ 2>/dev/null)
    to="$ROOT/backups/$(date +%Y%m%d-%H%M%S)${2:+-$2}"
    mkdir -p "$to"
    pull "$saves" "$to"
    [ -n "$(find "$to" -name saveData.yc -size +0)" ] || die "no save in ${to#"$ROOT"/}; don't install anything yet"
    echo "Saved to ${to#"$ROOT"/}: $(find "$to" -type f | wc -l | tr -d ' ') files"
    [ -z "$last" ] || { cmp -s "$last" "$(find "$to" -name saveData.yc)" && same="the same as" || same="different from"; echo "The save is $same ${last#"$ROOT"/}"; } ;;
  pull)
    [ $# = 3 ] || die "usage: phone.sh pull PATH DEST"
    mkdir -p "$3"; pull "$2" "$3"; find "$3" -type f | head -20 ;;
  shot)
    [ $# = 2 ] || die "usage: phone.sh shot FILE.png"
    pid="$(game_pid)"
    [ -n "$pid" ] || die "the game isn't running, so this would show something else on the user's phone"
    read -r id size light < <(screen)
    [ "$light" != off ] || die "the screen is off"
    ask capture screenshot --display-unique-id "$id" --destination "$2" || die "no picture: $(grep -m1 -i error "$tmp/say")"
    sips -Z 1400 "$2" >/dev/null; echo "$2 (screen $size, made smaller)" ;;
  press)
    shift; [ $# -gt 0 ] || die "usage: phone.sh press BUTTON..."
    pid="$(game_pid)"; [ -n "$pid" ] || die "the game isn't running"
    for b in "$@"; do ask notification post --name "shim.pad.$b" || die "couldn't send $b"; echo "pressed $b"; sleep "${GAP:-0.6}"; done ;;
  hold)
    [ $# -ge 3 ] || die "usage: phone.sh hold SECONDS BUTTON..."
    secs="$2"; shift 2; pid="$(game_pid)"; [ -n "$pid" ] || die "the game isn't running"
    for b in "$@"; do ask notification post --name "shim.pad.$b.hold" || die "couldn't send $b"; done
    sleep "$secs"
    for b in "$@"; do ask notification post --name "shim.pad.$b.release" || die "$b may still be held; relaunch the game"; done
    echo "held $* for about $secs s" ;;
  stats)
    log="${2:-$(ls -t "$ROOT"/logs/*.log 2>/dev/null | head -1)}"
    [ -f "$log" ] || die "no log"
    echo "$log"
    python3 -I - "$log" <<'PY'
import re, sys
rows = [dict(re.findall(r"(\w+)=(\S+)", l)) for l in open(sys.argv[1], errors="replace") if "SHIM STATS" in l]
if not rows: sys.exit("no SHIM STATS lines: the app didn't start, or this isn't a game log")
drawing = [r for r in rows if r["fps"] != "0"]
print(f"{len(rows)} seconds, {len(rows) - len(drawing)} of them without a picture")
if drawing:
    fps = sorted(int(r["fps"]) for r in drawing[3:] or drawing)
    print(f"fps: middle {fps[len(fps) // 2]}, lowest {fps[0]}, highest {fps[-1]}")
    mem = [int(r["mem"]) for r in drawing]
    print(f"memory: {mem[0]} MB at first, {mem[-1]} at the end, most {max(mem)}; {rows[-1]['avail']} left")
    half = mem[len(mem) // 2:]
    if len(half) >= 30: print(f"growth in the second half: {(half[-1] - half[0]) / len(half):+.2f} MB a second")
print("heat:", ", ".join(dict.fromkeys(r["thermal"] for r in rows)))
PY
    grep -E 'terminated due to|SHIM Metal .*FAILED|press dropped' "$log" | sort | uniq -c | head -5 || true ;;
  *) sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# //'; exit 2 ;;
esac
