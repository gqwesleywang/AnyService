#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$ROOT/build/AnyService.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "正在编译 AnyService..."
swiftc \
  -swift-version 5 \
  -O \
  -target arm64-apple-macosx13.0 \
  -framework SwiftUI \
  -framework AppKit \
  -framework Combine \
  -framework ServiceManagement \
  "$ROOT"/Sources/*.swift \
  -o "$MACOS_DIR/AnyService"

cp "$ROOT/Info.plist" "$CONTENTS_DIR/Info.plist"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"
chmod +x "$MACOS_DIR/AnyService"

echo "正在进行本地 ad-hoc 签名..."
codesign --force --deep --sign - "$APP_DIR"

echo "构建完成: $APP_DIR"
