#!/bin/bash
# Build shiibby and wrap it in a drag-to-Applications disk image: dist/shiibby-<version>.dmg
# The pets are included, so (as with package.sh) share the dmg only where the
# MiniMax H3 licence allows (Singapore). Leave them out with:
#   LOCAL_ARTWORK=0 bash scripts/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

bash scripts/build.sh
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/shiibby.app/Contents/Info.plist 2>/dev/null || echo dev)
OUT="dist/shiibby-${VERSION}.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

echo "→ staging disk image…"
cp -R build/shiibby.app "$STAGE/shiibby.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read me first.txt" <<'TXT'
Install: drag shiibby onto Applications.

First launch: macOS may say it cannot verify the app. Right-click shiibby in
Applications, choose Open, then Open again. You only need to do this once.

Then open Settings > Setup. Accessibility and Screen Recording are optional;
shiibby asks only when you press a button there.
TXT

mkdir -p dist
rm -f "$OUT"
hdiutil create -volname "shiibby" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
echo "✓ built $OUT ($(du -h "$OUT" | cut -f1))"
