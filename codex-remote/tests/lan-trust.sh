#!/bin/bash
# Run on a macOS runner. No key, real LAN address, or certificate leaves the temporary directory.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
cleanup() {
  rm -f "$work/leaf.key" "$work/leaf.der" "$work/lan.cnf" "$work/check"
  rmdir "$work"
}
trap cleanup EXIT
cat > "$work/lan.cnf" <<'CNF'
[req]
prompt=no
distinguished_name=dn
x509_extensions=tls
[dn]
CN=LAN fixture
[tls]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=IP:192.168.1.42
CNF
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 1 -config "$work/lan.cnf" \
  -keyout "$work/leaf.key" -outform DER -out "$work/leaf.der"
swiftc -swift-version 5 ios/ChatGPTRemote/{GatewayOrigin,Models,RemoteAPI}.swift \
  tests/lan-trust.swift -o "$work/check"
"$work/check" "$work/leaf.der"
