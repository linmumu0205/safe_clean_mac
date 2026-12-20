#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT=dist/validation-v040
mkdir -p "$OUT"
bash scripts/build-v030-fixture.sh
xcrun clang -fobjc-arc -c native/NativeFileReference.m -o "$OUT/reference.o"
COMMON=(-parse-as-library -O -module-cache-path dist/module-cache -import-objc-header native/NativeFileReference.h "$OUT/reference.o")
xcrun swiftc "${COMMON[@]}" dist/legacy-v030/*.swift native/Tests/BenchmarkV040.swift -o "$OUT/Benchmark-v030"
xcrun swiftc "${COMMON[@]}" -D BENCHMARK_QUERY_INDEX \
  native/ScanCore.swift native/FileSnapshot.swift native/PlanStore.swift native/CandidateRules.swift \
  native/IgnorePolicy.swift native/OperationLease.swift native/UpgradeSupport.swift native/CleaningExecutor.swift \
  native/OperationDatabase.swift native/ScanPreferences.swift native/CleanupBatch.swift native/ReviewSafety.swift native/FileQuery.swift \
  native/Tests/BenchmarkV040.swift -o "$OUT/Benchmark-v040"
FIXTURE="$(mktemp -d "$ROOT/$OUT/benchmark-files.XXXXXX")"
touch "$FIXTURE/.benchmark-fixture"
trap 'rm -rf "$FIXTURE"' EXIT
"$OUT/Benchmark-v040" "$FIXTURE" --prepare
for version in v030 v040; do
  /usr/bin/time -l "$OUT/Benchmark-$version" "$FIXTURE" > "$OUT/$version-performance.txt" 2> "$OUT/$version-resources.txt"
  cat "$OUT/$version-performance.txt"
done
{ sw_vers; uname -m; } > "$OUT/environment.txt"
