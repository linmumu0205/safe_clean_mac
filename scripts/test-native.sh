#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/dist"
bash "$ROOT/scripts/build-legacy-fixture.sh"
bash "$ROOT/scripts/build-v030-fixture.sh"
bash "$ROOT/scripts/build-v041-fixture.sh" --core
BASE="$ROOT/dist/core-v050"
mkdir -p "$BASE"
for name in CleanupBatch ReviewSafety FileQuery ScanCore FileSnapshot PlanStore CleaningExecutor OperationDatabase OperationLease ScanPreferences CandidateRules IgnorePolicy UpgradeSupport; do
  git -C "$ROOT" show "8e95335ae38549ca5fb7cbe5c564e6efd3a5fd5e:native/$name.swift" > "$BASE/$name.swift"
done
for name in NativeFileReference.h NativeFileReference.m; do
  git -C "$ROOT" show "8e95335ae38549ca5fb7cbe5c564e6efd3a5fd5e:native/$name" > "$BASE/$name"
done
xcrun clang -fobjc-arc -c "$BASE/NativeFileReference.m" -o "$BASE/NativeFileReference.o"
xcrun swiftc -parse-as-library -D FIXTURE_V050 -module-cache-path "$ROOT/dist/module-cache" \
  -import-objc-header "$BASE/NativeFileReference.h" "$BASE/NativeFileReference.o" \
  "$BASE/"*.swift "$ROOT/native/Tests/LegacyFixtureWriter.swift" -o "$ROOT/dist/V050FixtureWriter"
export SAFE_CLEAN_V050_WRITER="$ROOT/dist/V050FixtureWriter"
export SAFE_CLEAN_V041_WRITER="$ROOT/dist/V041FixtureWriter"
export SAFE_CLEAN_V030_WRITER="$ROOT/dist/V030FixtureWriter"
export SAFE_CLEAN_LEGACY_WRITER="$ROOT/dist/LegacyFixtureWriter"
export SAFE_CLEAN_INFO_PLIST="$ROOT/native/Info.plist"
xcrun clang -fobjc-arc -c "$ROOT/native/NativeFileReference.m" -o "$ROOT/dist/NativeFileReference-test.o"
xcrun swiftc -parse-as-library -module-cache-path "$ROOT/dist/module-cache" \
  -import-objc-header "$ROOT/native/NativeFileReference.h" "$ROOT/dist/NativeFileReference-test.o" \
  "$ROOT/native/FileSnapshot.swift" "$ROOT/native/ScanCore.swift" "$ROOT/native/PlanStore.swift" \
  "$ROOT/native/CleaningExecutor.swift" "$ROOT/native/OperationDatabase.swift" \
  "$ROOT/native/CleanupBatch.swift" "$ROOT/native/ReviewSafety.swift" \
  "$ROOT/native/ScanPreferences.swift" \
  "$ROOT/native/FileQuery.swift" \
  "$ROOT/native/CandidateRules.swift" "$ROOT/native/IgnorePolicy.swift" \
  "$ROOT/native/OperationLease.swift" \
  "$ROOT/native/UpgradeSupport.swift" \
  "$ROOT/native/Tests/CoreTests.swift" "$ROOT/native/Tests/CrashTests.swift" \
  "$ROOT/native/Tests/PolicyTests.swift" "$ROOT/native/Tests/UpgradeTests.swift" \
  "$ROOT/native/Tests/CoverageQueryTests.swift" "$ROOT/native/Tests/BatchTests.swift" "$ROOT/native/Tests/ReviewTests.swift" -o "$ROOT/dist/CoreTests"
"$ROOT/dist/CoreTests" "$@"
