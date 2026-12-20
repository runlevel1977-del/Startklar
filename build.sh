#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK="$(xcrun --show-sdk-path --sdk macosx)"
APP="$ROOT/build/Startklar.app"
INSTALLER="$ROOT/build/Startklar installieren.app"
DMG="$ROOT/build/Startklar-Installer.dmg"

if [ ! -f "$ROOT/App/AppIcon.icns" ]; then
  swift "$ROOT/make-icon.swift" "$ROOT/App"
  iconutil -c icns "$ROOT/App/AppIcon.iconset" -o "$ROOT/App/AppIcon.icns"
fi

rm -rf "$APP" "$INSTALLER" "$DMG"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mkdir -p "$INSTALLER/Contents/MacOS" "$INSTALLER/Contents/Resources"

build_one() {
  local target="$1"
  local out="$2"
  shift 2
  swiftc -parse-as-library -swift-version 5 -O -sdk "$SDK" -target "$target" \
    -framework AppKit -framework SwiftUI -framework CryptoKit \
    -o "$out" \
    "$@"
}

build_one "x86_64-apple-macosx15.0" "$ROOT/build/Startklar-x86_64" "$ROOT"/Shared/*.swift "$ROOT"/App/*.swift
build_one "arm64-apple-macosx15.0" "$ROOT/build/Startklar-arm64" "$ROOT"/Shared/*.swift "$ROOT"/App/*.swift
lipo -create "$ROOT/build/Startklar-x86_64" "$ROOT/build/Startklar-arm64" -output "$APP/Contents/MacOS/Startklar"

cp "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/App/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

build_one "x86_64-apple-macosx15.0" "$ROOT/build/Installer-x86_64" "$ROOT/Installer/InstallerMain.swift"
build_one "arm64-apple-macosx15.0" "$ROOT/build/Installer-arm64" "$ROOT/Installer/InstallerMain.swift"
lipo -create "$ROOT/build/Installer-x86_64" "$ROOT/build/Installer-arm64" -output "$INSTALLER/Contents/MacOS/StartklarInstaller"
cp "$ROOT/Installer/Info.plist" "$INSTALLER/Contents/Info.plist"
cp "$ROOT/App/AppIcon.icns" "$INSTALLER/Contents/Resources/AppIcon.icns"
ditto "$APP" "$INSTALLER/Contents/Resources/Startklar.app"
printf 'APPL????' > "$INSTALLER/Contents/PkgInfo"

IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'\"' '/Developer ID Application/ {print $2; exit}')"
sign_bundle() {
  local bundle="$1"
  if [ -n "$IDENTITY" ]; then
    codesign --force --sign "$IDENTITY" --timestamp --options runtime "$bundle"
  else
    codesign --force --sign - --timestamp=none "$bundle"
  fi
}
sign_bundle "$APP"
sign_bundle "$INSTALLER/Contents/Resources/Startklar.app"
sign_bundle "$INSTALLER"
if [ -n "$IDENTITY" ]; then
  echo "signed with Developer ID"
else
  echo "ad-hoc signed; Gatekeeper blocks other Macs until Developer ID and notarization"
fi

STAGE="$ROOT/build/dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$INSTALLER" "$STAGE/Startklar installieren.app"
hdiutil create -volname "Startklar" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

if pgrep -f "Startklar.app/Contents/MacOS/Startklar" >/dev/null; then
  pkill -f "Startklar.app/Contents/MacOS/Startklar" || true
  sleep 1
fi
DEST="$HOME/Applications/Startklar.app"
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
ditto "$APP" "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
echo "built $DEST"
echo "installer $DMG"
