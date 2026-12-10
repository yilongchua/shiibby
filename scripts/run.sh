#!/bin/bash
# Build + launch shiibby (menu-bar-only agent).
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build.sh
# Kill any previously running instance so the single-instance rule doesn't block relaunch.
pkill -x shiibby 2>/dev/null || true
sleep 0.3
open build/shiibby.app
echo "✓ shiibby launched — look for the dog icon in the menu bar"
