#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=dist/validation-v050
mkdir -p "$out"
bash scripts/build-v041-fixture.sh
common=(-parse-as-library -O -module-cache-path dist/module-cache)
xcrun swiftc "${common[@]}" -import-objc-header dist/legacy-v041/NativeFileReference.h \
  dist/legacy-v041/NativeFileReference.o dist/legacy-v041/*.swift native/Tests/BenchmarkV050.swift -o "$out/old"
xcrun clang -fobjc-arc -c native/NativeFileReference.m -o "$out/bridge.o"
xcrun swiftc "${common[@]}" -D CURRENT -import-objc-header native/NativeFileReference.h "$out/bridge.o" \
  native/{ScanCore,FileSnapshot,PlanStore,CandidateRules,IgnorePolicy,OperationLease,UpgradeSupport,CleaningExecutor,OperationDatabase,ScanPreferences,CleanupBatch,FileQuery,ReviewSafety}.swift \
  native/Tests/BenchmarkV050.swift -o "$out/new"
fixture="$(mktemp -d "$PWD/$out/review.XXXXXX")"
trap 'if [[ -d "$fixture" && "$fixture" == "$PWD/$out/review."* ]]; then rm -rf "$fixture"; fi' EXIT
for n in 10000 100000; do
    mkdir "$fixture/$n"
    touch "$fixture/$n/.benchmark-fixture"
    "$out/new" "$fixture/$n" "$n" --prepare
    for i in 1 2 3 4 5; do
        for version in old new; do
            path="$out/$n-$version-$i"
            "$out/$version" "$fixture/$n" "$n" > "$path.times"
            echo "$path $(cat "$path.times")"
        done
    done
done
