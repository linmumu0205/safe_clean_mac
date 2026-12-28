#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/dist"
APP="$OUT/Safe Clean Mac.app"
MODE="${1:---preview}"
case "$MODE" in
  --preview|--release) ;;
  *) printf 'Usage: bash scripts/build-macos.sh [--preview|--release]\n' >&2; exit 2 ;;
esac
if [[ "$MODE" == --release ]]; then
  : "${SAFE_CLEAN_SIGN_IDENTITY:?Set a Developer ID Application signing identity}"
  : "${SAFE_CLEAN_NOTARY_PROFILE:?Set a stored notarytool Keychain profile name}"
  if [[ "$SAFE_CLEAN_SIGN_IDENTITY" != "Developer ID Application:"* ]]; then
    printf 'Release signing requires a Developer ID Application identity.\n' >&2
    exit 2
  fi
fi
ARCH="${SAFE_CLEAN_ARCH:-arm64}"
case "$ARCH" in arm64|x86_64) ;; *) printf 'Unsupported architecture: %s\n' "$ARCH" >&2; exit 2 ;; esac
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/native/Info.plist")"
LABEL=preview
if [[ "$MODE" == --release ]]; then LABEL=release; fi
DMG="$OUT/SafeCleanMac-$VERSION-$LABEL-$ARCH.dmg"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
bash "$ROOT/scripts/build-icons.sh"
cp "$OUT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
xcrun clang -fobjc-arc -target "$ARCH-apple-macos13.0" \
  -c "$ROOT/native/NativeFileReference.m" -o "$OUT/NativeFileReference.o"

xcrun swiftc -parse-as-library -O -target "$ARCH-apple-macos13.0" \
  -import-objc-header "$ROOT/native/NativeFileReference.h" "$OUT/NativeFileReference.o" \
  -module-cache-path "$OUT/module-cache" \
  "$ROOT/native/ScanCore.swift" "$ROOT/native/FileSnapshot.swift" "$ROOT/native/PlanStore.swift" \
  "$ROOT/native/CleaningExecutor.swift" "$ROOT/native/OperationDatabase.swift" \
  "$ROOT/native/CleanupBatch.swift" "$ROOT/native/ReviewSafety.swift" "$ROOT/native/BatchViews.swift" \
  "$ROOT/native/BatchLifetime.swift" "$ROOT/native/WorkspaceWindow.swift" "$ROOT/native/WindowCommands.swift" \
  "$ROOT/native/FileQuery.swift" "$ROOT/native/FileQueryModel.swift" "$ROOT/native/FileReviewView.swift" \
  "$ROOT/native/CoverageViews.swift" "$ROOT/native/SelectedFilesView.swift" \
  "$ROOT/native/ScanPreferences.swift" \
  "$ROOT/native/CandidateRules.swift" "$ROOT/native/IgnorePolicy.swift" \
  "$ROOT/native/ApplicationCatalog.swift" "$ROOT/native/CandidateModel.swift" "$ROOT/native/CandidateViews.swift" \
  "$ROOT/native/OperationLease.swift" \
  "$ROOT/native/UpgradeSupport.swift" \
  "$ROOT/native/Presentation.swift" \
  "$ROOT/native/ManagementViews.swift" \
  "$ROOT/native/SavedPlansView.swift" \
  "$ROOT/native/ActionReport.swift" \
  "$ROOT/native/SafeCleanMac.swift" -o "$APP/Contents/MacOS/SafeCleanMac"
cp "$ROOT/native/Info.plist" "$APP/Contents/Info.plist"
if [[ "$MODE" == --release ]]; then
  codesign --force --options runtime --timestamp --sign "$SAFE_CLEAN_SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

STAGE="$(mktemp -d "$OUT/dmg-stage.XXXXXX")"
trap 'printf "Staging directory: %s\n" "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Safe Clean Mac" -srcfolder "$STAGE" \
  -ov -format UDZO "$DMG"
if [[ "$MODE" == --release ]]; then
  codesign --timestamp --sign "$SAFE_CLEAN_SIGN_IDENTITY" "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$SAFE_CLEAN_NOTARY_PROFILE" \
    --wait --timeout 10m --output-format plist > "$OUT/notarization.plist"
  STATUS="$(/usr/libexec/PlistBuddy -c 'Print :status' "$OUT/notarization.plist")"
  if [[ "$STATUS" != Accepted ]]; then
    printf 'Notarization was not accepted. See dist/notarization.plist.\n' >&2
    exit 1
  fi
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
fi
hdiutil verify "$DMG"
(cd "$OUT" && shasum -a 256 "$(basename "$DMG")") > "$DMG.sha256"
printf 'Built %s (%s)\n' "$DMG" "$LABEL"
