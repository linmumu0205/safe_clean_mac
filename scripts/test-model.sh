#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
mkdir -p dist
xcrun clang -fobjc-arc -c native/NativeFileReference.m -o dist/NativeFileReference-model.o
xcrun swiftc -parse-as-library -D SAFE_CLEAN_UI_PREVIEW -module-cache-path dist/module-cache \
  -import-objc-header native/NativeFileReference.h dist/NativeFileReference-model.o \
  native/*.swift native/Tests/ModelTests.swift native/Tests/WorkspaceTests.swift -o dist/ModelTests
dist/ModelTests "$@"
