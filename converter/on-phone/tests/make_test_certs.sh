# Made-up certificates in $W, all with the password "test". Sourced by test_phone_sign.sh and test_setup.sh.
q() { "$@" 2>/dev/null; }
cat > "$W/x.cnf" <<'C'
[ca]
basicConstraints=critical,CA:true
keyUsage=critical,keyCertSign
[leaf]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
C
new=/opt/homebrew/bin/openssl; old=/usr/bin/openssl  # Homebrew's and the Mac's own write certificate files differently
"$new" x509 -help 2>&1 | grep -q not_after || { echo "needs OpenSSL 3.4 or later: brew install openssl"; exit 1; }
q $old req -x509 -newkey rsa:2048 -nodes -keyout "$W/root.key" -out "$W/root.pem" -days 30 -subj "/CN=Made Up Root" -extensions ca -config <(cat "$W/x.cnf"; printf '[req]\ndistinguished_name=d\n[d]\n')
issue() {  # name, issuer, extensions, days, subject; the key is there already
  q $old req -new -key "$W/$1.key" -subj "$5" -config <(printf '[req]\ndistinguished_name=d\n[d]\n') | q $old x509 -req -CA "$W/$2.pem" -CAkey "$W/$2.key" -set_serial $RANDOM$RANDOM$RANDOM -days "$4" -sha256 -extfile "$W/x.cnf" -extensions "$3" -out "$W/$1.pem"
}
for k in middle rsa expired; do q $old genrsa -out "$W/$k.key" 2048; done; q $old ecparam -name prime256v1 -genkey -noout -out "$W/ec.key"
issue middle root ca 30 "/CN=Made Up Middle"
issue rsa middle leaf 20 "/UID=X1/CN=Made Up Person (X1)/OU=TEAM123456/O=Made Up/C=US"
issue ec middle leaf 20 "/UID=X2/CN=Made Up Other (X2)/OU=TEAM123456/O=Made Up/C=US"
$new req -new -key "$W/expired.key" -subj "/CN=Made Up Late/OU=TEAM123456" | q $new x509 -req -CA "$W/middle.pem" -CAkey "$W/middle.key" -not_before 20250101000000Z -not_after 20250201000000Z -extfile "$W/x.cnf" -extensions leaf -out "$W/expired.pem"
for c in root middle; do $old x509 -in "$W/$c.pem" -outform DER -out "$W/$c.der"; done
$new pkcs12 -export -inkey "$W/rsa.key" -in "$W/rsa.pem" -passout pass:test -out "$W/rsa.p12"            # today's format
$old pkcs12 -export -inkey "$W/rsa.key" -in "$W/rsa.pem" -passout pass:test -out "$W/rsa-old.p12"        # the older one
$new pkcs12 -export -inkey "$W/ec.key" -in "$W/ec.pem" -passout pass:test -out "$W/ec.p12"
$new pkcs12 -export -inkey "$W/expired.key" -in "$W/expired.pem" -passout pass:test -out "$W/expired.p12"
$new pkcs12 -export -nokeys -in "$W/rsa.pem" -passout pass:test -out "$W/nokey.p12"
