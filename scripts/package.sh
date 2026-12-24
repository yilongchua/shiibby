#!/bin/bash
# Zip the release artifact into dist/.
set -euo pipefail
cd "$(dirname "$0")/.."
# Includes the illustrated pets. MiniMax H3's licence excludes the US, EU, UK and
# South Korea, so share this zip only in Singapore. Leave the pets out with:
# LOCAL_ARTWORK=0 bash scripts/package.sh
bash scripts/build.sh
mkdir -p dist
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/shiibby.app/Contents/Info.plist 2>/dev/null || echo dev)
OUT="dist/shiibby-${VERSION}.zip"
rm -f "$OUT"
ditto -c -k --keepParent build/shiibby.app "$OUT"
echo "✓ packaged $OUT"
