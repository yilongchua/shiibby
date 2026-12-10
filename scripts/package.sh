#!/bin/bash
# Zip the release artifact into dist/.
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build.sh
mkdir -p dist
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/shiibby.app/Contents/Info.plist 2>/dev/null || echo dev)
OUT="dist/shiibby-${VERSION}.zip"
rm -f "$OUT"
ditto -c -k --keepParent build/shiibby.app "$OUT"
echo "✓ packaged $OUT"
