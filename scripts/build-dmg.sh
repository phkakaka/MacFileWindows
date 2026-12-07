#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build/ReleaseBuild"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="MacFileWindows"
DMG_PATH="$DIST_DIR/${APP_NAME}.dmg"

cd "$ROOT_DIR"

echo "==> 生成 Xcode 工程"
xcodegen generate

echo "==> 编译 Release 应用"
xcodebuild \
  -project "${APP_NAME}.xcodeproj" \
  -scheme "${APP_NAME}" \
  -configuration Release \
  -destination "platform=macOS" \
  -derivedDataPath "$BUILD_DIR" \
  clean build

APP_PATH="$BUILD_DIR/Build/Products/Release/${APP_NAME}.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "未找到编译产物: $APP_PATH" >&2
  exit 1
fi

echo "==> 制作 DMG 安装包"
STAGE_DIR="$BUILD_DIR/dmg-stage"
rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR" "$DIST_DIR"
cp -R "$APP_PATH" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "✅ 打包完成: $DMG_PATH"
