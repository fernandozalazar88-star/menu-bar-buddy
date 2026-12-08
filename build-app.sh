#!/bin/zsh
# Menu Bar Buddy — reproducible local build (no Xcode required).
# Builds with swiftc + Command Line Tools SDK, ad-hoc signs the bundle.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="MenuBarBuddy"
BUNDLE_ID="com.menubarbuddy.app"
APP_DIR="dist/${APP_NAME}.app"
CONTENTS="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RESOURCES_DIR="${CONTENTS}/Resources"

echo "==> Resolving SDK..."
SDK="$(xcrun --show-sdk-path)"
if [[ -z "$SDK" || ! -d "$SDK" ]]; then
  echo "ERROR: SDK not found via xcrun --show-sdk-path" >&2
  exit 1
fi
echo "SDK: $SDK"
swift --version

echo "==> Cleaning dist/..."
rm -rf dist
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> Compiling (arm64, macOS 14.0)..."
swiftc -parse-as-library -O \
  -sdk "$SDK" \
  -target arm64-apple-macosx14.0 \
  -framework SwiftUI -framework AppKit -framework IOKit \
  -o "$MACOS_DIR/$APP_NAME" \
  src/*.swift

echo "==> Copying resources..."
if [[ -d Resources && -n "$(ls -A Resources 2>/dev/null)" ]]; then
  cp -R Resources/. "$RESOURCES_DIR/"
fi
cp Info.plist "$CONTENTS/Info.plist"

echo "==> Validating Info.plist..."
plutil -lint "$CONTENTS/Info.plist"
plutil -p "$CONTENTS/Info.plist"

echo "==> Ad-hoc signing..."
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_DIR"
codesign --verify --verbose=2 "$APP_DIR"

echo "==> Checking executable..."
file "$MACOS_DIR/$APP_NAME"
find "$APP_DIR" -type f | sort

echo "==> Creating transfer zip (ditto preserves the bundle)..."
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "${APP_NAME}.zip"

echo "==> Done: $APP_DIR"
du -sh "$APP_DIR"
