#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
REV=57a451e96ab3dd8397eaf872546f0de8b32149b9
OUT=dist/legacy-v041
if [[ "${1:-}" == --core ]]; then OUT=dist/core-v041; fi
mkdir -p "$OUT"
for name in CleanupBatch.swift FileQuery.swift ScanCore.swift FileSnapshot.swift PlanStore.swift CleaningExecutor.swift OperationDatabase.swift OperationLease.swift ScanPreferences.swift CandidateRules.swift IgnorePolicy.swift UpgradeSupport.swift NativeFileReference.h NativeFileReference.m; do
  git show "$REV:native/$name" > "$OUT/$name"
done
xcrun clang -fobjc-arc -c "$OUT/NativeFileReference.m" -o "$OUT/NativeFileReference.o"
if [[ "${1:-}" != --core ]]; then exit 0; fi
xcrun swiftc -parse-as-library -D FIXTURE_V041 -module-cache-path dist/module-cache \
  -import-objc-header "$OUT/NativeFileReference.h" "$OUT/NativeFileReference.o" \
  "$OUT/"*.swift native/Tests/LegacyFixtureWriter.swift -o dist/V041FixtureWriter
