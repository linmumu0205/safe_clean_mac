#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/dist"
bash "$ROOT/scripts/build-legacy-fixture.sh"
bash "$ROOT/scripts/build-v030-fixture.sh"
export SAFE_CLEAN_V030_WRITER="$ROOT/dist/V030FixtureWriter"
export SAFE_CLEAN_LEGACY_WRITER="$ROOT/dist/LegacyFixtureWriter"
export SAFE_CLEAN_INFO_PLIST="$ROOT/native/Info.plist"
xcrun clang -fobjc-arc -DSCM_EXPERIMENTAL_RESTORE -c "$ROOT/native/NativeFileReference.m" -o "$ROOT/dist/NativeFileReference-test.o"
xcrun swiftc -parse-as-library -module-cache-path "$ROOT/dist/module-cache" \
  -Xcc -DSCM_EXPERIMENTAL_RESTORE \
  -import-objc-header "$ROOT/native/NativeFileReference.h" "$ROOT/dist/NativeFileReference-test.o" \
  "$ROOT/native/FileSnapshot.swift" "$ROOT/native/ScanCore.swift" "$ROOT/native/PlanStore.swift" \
  "$ROOT/native/CleaningExecutor.swift" "$ROOT/native/OperationDatabase.swift" \
  "$ROOT/native/CleanupBatch.swift" \
  "$ROOT/native/ScanPreferences.swift" \
  "$ROOT/native/FileQuery.swift" \
  "$ROOT/native/CandidateRules.swift" "$ROOT/native/IgnorePolicy.swift" \
  "$ROOT/native/OperationLease.swift" \
  "$ROOT/native/UpgradeSupport.swift" \
  "$ROOT/native/Tests/CoreTests.swift" "$ROOT/native/Tests/CrashTests.swift" \
  "$ROOT/native/Tests/PolicyTests.swift" "$ROOT/native/Tests/UpgradeTests.swift" \
  "$ROOT/native/Tests/CoverageQueryTests.swift" "$ROOT/native/Tests/BatchTests.swift" -o "$ROOT/dist/CoreTests"
"$ROOT/dist/CoreTests" "$@"
