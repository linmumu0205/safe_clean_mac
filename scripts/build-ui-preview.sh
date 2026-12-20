#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/dist"
APP="$OUT/Safe Clean UI Preview.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [[ ! -f "$OUT/AppIcon.icns" ]]; then bash "$ROOT/scripts/build-icons.sh"; fi
cp "$OUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
xcrun clang -fobjc-arc -c "$ROOT/native/NativeFileReference.m" -o "$OUT/NativeFileReference-ui.o"
xcrun swiftc -parse-as-library -O -D SAFE_CLEAN_UI_PREVIEW \
  -module-cache-path "$OUT/module-cache" \
  -import-objc-header "$ROOT/native/NativeFileReference.h" "$OUT/NativeFileReference-ui.o" \
  "$ROOT/native/"*.swift "$ROOT/native/Tests/HistoryPreviewApp.swift" "$ROOT/native/Tests/V050DesignPreview.swift" "$ROOT/native/Tests/BatchFixturePreview.swift" \
  -o "$APP/Contents/MacOS/SafeCleanMac"
cp "$ROOT/native/Info.plist" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.linmumu0205.safecleanmac.uipreview.v03' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName Safe Clean UI Preview' "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
printf 'Read-only history UI preview built: %s\n' "$APP"
