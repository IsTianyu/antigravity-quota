#!/usr/bin/env bash
set -euo pipefail

# 编译打包 Antigravity Quota.app（纯系统 Swift + WKWebView + Vision，零第三方依赖）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$ROOT_DIR/app"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Antigravity Quota.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"
ARCH="${TARGET_ARCH:-$(uname -m)}"
TMP_BUILD="$(mktemp -d)"

cleanup() {
  rm -rf "$TMP_BUILD"
}
trap cleanup EXIT

INSTALL=false
if [ "${1:-}" = "--install" ]; then
  INSTALL=true
fi

echo "1/4 编译原生二进制 (Swift -> ${ARCH})..."
mkdir -p "$MACOS_DIR" "$RES_DIR" "$TMP_BUILD/module-cache"
swiftc -O \
  -module-cache-path "$TMP_BUILD/module-cache" \
  -target "${ARCH}-apple-macosx13.0" \
  -framework Cocoa \
  -framework WebKit \
  -framework Vision \
  -framework UniformTypeIdentifiers \
  "$APP_DIR/main.swift" \
  -o "$MACOS_DIR/AntigravityQuota"

echo "2/4 生成应用图标 (AppIcon.icns)..."
swift -module-cache-path "$TMP_BUILD/module-cache" "$APP_DIR/generate_icon.swift" "$RES_DIR/AppIcon.icns"

echo "3/4 组装 Bundle 资源..."
cp "$APP_DIR/Info.plist" "$CONTENTS/Info.plist"
cp "$APP_DIR/ui.html" "$RES_DIR/ui.html"
printf 'APPL????' > "$CONTENTS/PkgInfo"

echo "4/4 本地 ad-hoc 签名..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
echo "✓ 已生成: $APP_BUNDLE"

if [ "$INSTALL" = true ]; then
  TARGET="/Applications/Antigravity Quota.app"
  echo "正在安装到 $TARGET ..."
  rm -rf "$TARGET"
  ditto "$APP_BUNDLE" "$TARGET"
  codesign --verify --deep --strict "$TARGET"
  echo "✓ 已安装: $TARGET"
fi
