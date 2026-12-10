#!/bin/bash
# Build + run the chat verification harnesses (not part of the unit suite).
#
#   ./scripts/verify/build.sh mock    → OAI provider vs local mock SSE server
#   ./scripts/verify/build.sh live    → both providers against real endpoints
#                                       (needs vLLM reachable + hermes CLI)
#
# Harnesses use top-level code, which swiftc only allows in a file named
# main.swift — hence the copy-to-temp dance.
set -euo pipefail
cd "$(dirname "$0")"
REPO="$(cd ../.. && pwd)"
SDK=$(xcrun --sdk macosx --show-sdk-path)
TARGET=arm64-apple-macos13.0

CHAT_SRCS="$REPO/src/chat/ChatProvider.swift $REPO/src/chat/ProviderRegistry.swift \
$REPO/src/chat/Availability.swift $REPO/src/chat/providers/OpenAICompatible.swift \
$REPO/src/chat/providers/HermesCLI.swift $REPO/src/settings/Settings.swift"

build_harness() { # $1 = source file, $2 = output name
  local tmp; tmp=$(mktemp -d)
  cp "$1" "$tmp/main.swift"
  swiftc -target "$TARGET" -sdk "$SDK" "$tmp/main.swift" $CHAT_SRCS -o "$2"
  rm -rf "$tmp"
}

case "${1:-mock}" in
  mock)
    echo "→ starting mock SSE server on 127.0.0.1:8765…"
    python3 mock_oai_server.py & MOCK=$!
    trap 'kill $MOCK 2>/dev/null || true' EXIT
    sleep 1
    echo "→ building mock probe…"
    build_harness mock_oai_probe.swift "$REPO/build/shiibby-mockoai"
    echo "→ running…"
    "$REPO/build/shiibby-mockoai"
    ;;
  live)
    echo "→ building chatlive…"
    build_harness chatlive.swift "$REPO/build/shiibby-chatlive"
    echo "→ running (needs network: vLLM at configured endpoint + hermes CLI)…"
    "$REPO/build/shiibby-chatlive"
    ;;
  *)
    echo "usage: $0 [mock|live]"; exit 2
    ;;
esac
