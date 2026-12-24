#!/bin/bash
# shiibby build: swiftc → hand-assembled .app bundle → ad-hoc codesign.
# No Xcode project, no third-party dependencies (REQ-SYS-04).
set -euo pipefail
cd "$(dirname "$0")/.."

SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p build

echo "→ compiling (swiftc, single module)…"
swiftc -O \
  -target arm64-apple-macos13.0 \
  -sdk "$SDK" \
  $(find src -name '*.swift' | sort) \
  -o build/shiibby

APP=build/shiibby.app
echo "→ assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/shiibby       "$APP/Contents/MacOS/shiibby"
cp assets/Info.plist   "$APP/Contents/Info.plist"
printf 'APPL????'      > "$APP/Contents/PkgInfo"
# Icons: AppIcon.icns (Finder/Launchpad) + MenuBarIcon template PNGs. Regenerate with scripts/make-icons.py.
if [ -d assets/icons ]; then
  cp assets/icons/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp assets/icons/MenuBarIcon.png assets/icons/MenuBarIcon@2x.png "$APP/Contents/Resources/"
fi
if [ -d assets/sprites ]; then
  cp -R assets/sprites "$APP/Contents/Resources/sprites"
fi
# Illustrated pets: local artwork, not in git (licence, see docs/character-assets.md).
if [ -d artwork-h3 ] && [ "${LOCAL_ARTWORK:-1}" = 1 ]; then
  pets=()
  for pet in artwork-h3/*/motions.json; do
    [ -e "$pet" ] || continue
    from=$(dirname "$pet"); to="$APP/Contents/Resources/sprites/$(basename "$from")"
    mkdir -p "$to"
    rsync -a --exclude source --exclude '*.mp4' "$from/" "$to/"
    pets+=("$to")
  done
  # Smaller pictures when Pillow is installed; without it the app is only larger.
  if [ ${#pets[@]} -gt 0 ] && python3 -c 'import PIL' 2>/dev/null; then
    echo "→ shrink pet pictures…"
    for to in "${pets[@]}"; do python3 scripts/shrink-artwork.py "$to"; done
  fi
fi

echo "→ codesign…"
if security find-certificate -c "shiibby-local" >/dev/null 2>&1; then
  codesign --force --deep --sign "shiibby-local" --identifier local.shiibby "$APP"
  echo "  signed with stable identity 'shiibby-local' (TCC/Accessibility grants persist across rebuilds)"
else
  codesign --force --sign - "$APP"
  echo "  ad-hoc signed — run 'bash scripts/setup-signing.sh' once so Accessibility grants survive rebuilds"
fi

echo "✓ built $APP"
