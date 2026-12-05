#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if ! git cat-file -e 0c6f5a4:native/OperationDatabase.swift 2>/dev/null; then
  printf 'Cross-version tests require repository history containing published commit 0c6f5a4. Use a full Git clone.\n' >&2
  exit 2
fi
OUT=dist/legacy-v020
mkdir -p "$OUT"
for name in ScanCore.swift FileSnapshot.swift PlanStore.swift CleaningExecutor.swift OperationDatabase.swift OperationLease.swift ScanPreferences.swift NativeFileReference.h NativeFileReference.m; do
  git show "0c6f5a4:native/$name" > "$OUT/$name"
done
xcrun clang -fobjc-arc -c "$OUT/NativeFileReference.m" -o "$OUT/NativeFileReference.o"
xcrun swiftc -parse-as-library -module-cache-path dist/module-cache \
  -import-objc-header "$OUT/NativeFileReference.h" "$OUT/NativeFileReference.o" \
  "$OUT/"*.swift native/Tests/LegacyFixtureWriter.swift -o dist/LegacyFixtureWriter
