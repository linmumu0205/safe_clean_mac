#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
mkdir -p dist/validation
# Pin the published baseline; never change the working tree to benchmark it.
git show 0c6f5a4:native/ScanCore.swift > dist/Benchmark-baseline-ScanCore.swift
xcrun clang -fobjc-arc -c native/NativeFileReference.m -o dist/NativeFileReference-benchmark.o
COMMON=(-parse-as-library -O -module-cache-path dist/module-cache
  -import-objc-header native/NativeFileReference.h dist/NativeFileReference-benchmark.o native/FileSnapshot.swift)
xcrun swiftc "${COMMON[@]}" dist/Benchmark-baseline-ScanCore.swift native/Tests/Benchmark.swift -o dist/Benchmark-baseline
xcrun swiftc "${COMMON[@]}" -D BENCHMARK_INDEX native/ScanCore.swift native/CandidateRules.swift \
  native/IgnorePolicy.swift native/PlanStore.swift native/OperationLease.swift native/UpgradeSupport.swift \
  native/CleaningExecutor.swift native/OperationDatabase.swift native/CleanupBatch.swift native/ReviewSafety.swift native/ScanPreferences.swift native/Tests/Benchmark.swift -o dist/Benchmark-current
for variant in baseline current; do
  /usr/bin/time -l "dist/Benchmark-$variant" > "dist/validation/$variant-benchmark.txt" 2> "dist/validation/$variant-benchmark-time.txt"
  cat "dist/validation/$variant-benchmark.txt"
done
sw_vers
uname -m
