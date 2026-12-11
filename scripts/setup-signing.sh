#!/bin/bash
# One-time: create a STABLE self-signed code-signing identity "shiibby-local" so
# Accessibility (and other TCC) grants persist across rebuilds.
#
# Why: without a stable identity, scripts/build.sh ad-hoc-signs the app and every
# rebuild changes the cdhash, which macOS treats as a different app — so the
# user's Accessibility grant (needed by REQ-BEH-09 icon perching and REQ-BEH-10
# arrow control) is invalidated on every rebuild. A stable self-signed cert makes
# the app's designated requirement reference the cert instead of the cdhash, so
# one grant survives all future rebuilds signed with the same cert.
#
# The private key lives ONLY in the login keychain — it is never written to the
# repo. Re-running is safe (no-op if the identity already exists).
set -euo pipefail
NAME="shiibby-local"

if security find-certificate -c "$NAME" >/dev/null 2>&1; then
  echo "✓ signing identity '$NAME' already present — nothing to do"
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/ss.cnf" <<'EOF'
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = shiibby-local
[v3]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

openssl req -x509 -newkey rsa:2048 -keyout "$TMP/ss.key" -out "$TMP/ss.crt" \
  -days 3650 -nodes -config "$TMP/ss.cnf" >/dev/null 2>&1

# Import cert + key separately (avoids a LibreSSL PKCS12 MAC mismatch on import).
# -A lets codesign use the key without a GUI prompt.
security import "$TMP/ss.crt" -k ~/Library/Keychains/login.keychain-db -A -T /usr/bin/codesign >/dev/null
security import "$TMP/ss.key" -k ~/Library/Keychains/login.keychain-db -A -T /usr/bin/codesign >/dev/null

echo "✓ created self-signed code-signing identity '$NAME' (private key in login keychain only)"
echo "  Rebuild with scripts/build.sh, grant Accessibility once, and the grant persists."
