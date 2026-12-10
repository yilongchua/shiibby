#!/bin/bash
# Compile + run the pure-logic unit test suite (headless, no GUI).
# Compiles every src file except the app entry point, plus tests/.
set -euo pipefail
cd "$(dirname "$0")/.."

SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p build

echo "→ compiling tests…"
swiftc \
  -target arm64-apple-macos13.0 \
  -sdk "$SDK" \
  $(find src -name '*.swift' ! -name 'main.swift' | sort) \
  $(find tests -name '*.swift' | sort) \
  -o build/shiibby-tests

echo "→ running tests…"
./build/shiibby-tests
