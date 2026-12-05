#!/bin/bash
set -euo pipefail
DMG="${1:?Usage: bash scripts/verify-dmg.sh path/to/package.dmg}"
INSTALL_ROOT="${2:-}"
MOUNT="$(mktemp -d "${TMPDIR:-/tmp}/safe-clean-mount.XXXXXX")"
ATTACHED=0
finish() {
  if [[ "$ATTACHED" == 1 ]]; then hdiutil detach "$MOUNT"; fi
  rmdir "$MOUNT"
}
trap finish EXIT
hdiutil verify "$DMG"
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT" "$DMG"
ATTACHED=1
APP="$MOUNT/Safe Clean Mac.app"
test -x "$APP/Contents/MacOS/SafeCleanMac"
test -s "$APP/Contents/Resources/AppIcon.icns"
test "$(readlink "$MOUNT/Applications")" == /Applications
plutil -lint "$APP/Contents/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
if [[ -n "${SAFE_CLEAN_EXPECTED_VERSION:-}" ]]; then
  test "$VERSION" == "$SAFE_CLEAN_EXPECTED_VERSION"
fi
printf 'Mounted app version: %s\n' "$VERSION"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
if [[ -n "${SAFE_CLEAN_EXPECTED_BUILD:-}" ]]; then test "$BUILD" == "$SAFE_CLEAN_EXPECTED_BUILD"; fi
printf 'Mounted app build: %s\n' "$BUILD"
codesign --verify --deep --strict "$APP"
if [[ -n "$INSTALL_ROOT" ]]; then
  mkdir -p "$INSTALL_ROOT"
  COPIED="$INSTALL_ROOT/Safe Clean Mac.app"
  if [[ -e "$COPIED" || -L "$COPIED" ]]; then
    printf 'Refusing to overwrite an existing app: %s\n' "$COPIED" >&2
    exit 1
  fi
  ditto "$APP" "$COPIED"
  codesign --verify --deep --strict "$COPIED"
  diff -qr "$APP" "$COPIED"
  printf 'Verified standalone installation copy: %s\n' "$COPIED"
fi
printf 'Verified mounted app, signature integrity, plist and Applications shortcut.\n'
