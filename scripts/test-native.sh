#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/dist"
xcrun clang -fobjc-arc -DSCM_EXPERIMENTAL_RESTORE -c "$ROOT/native/NativeFileReference.m" -o "$ROOT/dist/NativeFileReference-test.o"
xcrun swiftc -parse-as-library -module-cache-path "$ROOT/dist/module-cache" \
  -Xcc -DSCM_EXPERIMENTAL_RESTORE \
  -import-objc-header "$ROOT/native/NativeFileReference.h" "$ROOT/dist/NativeFileReference-test.o" \
  "$ROOT/native/FileSnapshot.swift" "$ROOT/native/ScanCore.swift" "$ROOT/native/PlanStore.swift" \
  "$ROOT/native/CleaningExecutor.swift" "$ROOT/native/OperationDatabase.swift" \
  "$ROOT/native/ScanPreferences.swift" \
  "$ROOT/native/OperationLease.swift" \
  "$ROOT/native/Tests/CoreTests.swift" "$ROOT/native/Tests/CrashTests.swift" -o "$ROOT/dist/CoreTests"
"$ROOT/dist/CoreTests" "$@"
