#!/bin/bash
# Tests the phone's signing code on the Mac with made-up certificates, which never touch the Keychain.
# usage: test_phone_sign.sh <folder with MinaTheHollower and libsteam_api.dylib from test_phone_convert> <file signed by codesign>
set -euo pipefail
cd "$(dirname "$0")"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp "$1/MinaTheHollower" "$1/libsteam_api.dylib" "$W/"
. ./make_test_certs.sh
echo 'int answer(void) { return 42; }' > "$W/small.c"
xcrun -sdk macosx clang -arch arm64 -dynamiclib -Wl,-no_adhoc_codesign "$W/small.c" -o "$W/small.dylib"
xcrun -sdk macosx clang -fobjc-arc -g -O1 -fsanitize=address,undefined -Wall -Wno-deprecated-declarations test_phone_sign.m ../LocalConvert.m -framework Foundation -framework Security -o "$W/test"
bad=0; "$W/test" "$W" "$2" || bad=1
for seed in 1 2 3 4; do UBSAN_OPTIONS=halt_on_error=1 "$W/test" "$W" "$2" $seed > "$W/damage$seed" 2>&1 || echo "FAIL damage test $seed" >> "$W/damage$seed" & done
check() { if [ "$2" = yes ]; then echo "ok   $1"; else echo "FAIL $1"; bad=1; fi; }
for f in MinaTheHollower libsteam_api.dylib small.dylib; do
  codesign --verify --strict -vv "$W/$f.adhoc" 2>"$W/said" && r=yes || { r=no; cat "$W/said"; }; check "$f: codesign accepts the ad hoc signature" $r
  cp "$W/$f.adhoc" "$W/bent"; printf '\x5a' | dd of="$W/bent" bs=1 seek=9000 conv=notrunc 2>/dev/null; ! cmp -s "$W/$f.adhoc" "$W/bent"
  codesign --verify "$W/bent" 2>/dev/null && r=no || r=yes; check "$f: codesign notices one changed byte" $r
  for p in rsa rsa-old ec; do
    # The people are made up, so "not trusted" is the only complaint allowed.
    said="$(codesign --verify --strict -vv "$W/$f.$p" 2>&1 || true)"; case "$said" in *NOT_TRUSTED*|*"valid on disk"*) r=yes;; *) r=no; echo "$said";; esac; check "$f: codesign finds the $p signature intact, only not trusted" $r
    codesign -dvv "$W/$f.$p" 2>"$W/said"; [ "$(grep -c '^Authority=Made Up' "$W/said")" = 3 ] && grep -q TeamIdentifier=TEAM123456 "$W/said" && r=yes || { r=no; cat "$W/said"; }; check "$f: codesign reads the certificates and the team" $r
    python3 -I - "$W/$f.$p" "$W/m" <<'P'
import struct, sys
b = open(sys.argv[1], 'rb').read(); at = 32
for _ in range(struct.unpack_from('<I', b, 16)[0]):
    c, n = struct.unpack_from('<II', b, at)
    if c == 0x1d: off = struct.unpack_from('<I', b, at + 8)[0]
    at += n
for i in range(struct.unpack_from('>I', b, off + 8)[0]):
    slot, o = struct.unpack_from('>II', b, off + 12 + 8 * i); n = struct.unpack_from('>I', b, off + o + 4)[0]
    if slot in (0, 0x10000): open(sys.argv[2] + ('.cms' if slot else '.cd'), 'wb').write(b[off + o + (8 if slot else 0):off + o + n])
P
    q $new cms -verify -binary -inform DER -in "$W/m.cms" -content "$W/m.cd" -CAfile "$W/root.pem" -purpose any -out /dev/null && r=yes || r=no; check "$f: OpenSSL verifies the $p message up to the root" $r
  done
done
wait; cat "$W"/damage?; ! grep -q FAIL "$W"/damage? || bad=1
[ -z "$(security find-certificate -a -c 'Made Up' 2>/dev/null)" ] && r=yes || r=no; check "nothing was added to the Keychain" $r
exit $bad
