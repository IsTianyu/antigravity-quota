#!/usr/bin/env bash
set -euo pipefail

# 将官方 Antigravity CLI (agy) 安装到指定目录（默认 ~/.local/bin）
TARGET_DIR="${1:-$HOME/.local/bin}"
TMP_SCRIPT="$(mktemp)"

cleanup() {
  rm -f "$TMP_SCRIPT"
}
trap cleanup EXIT

echo "正在下载官方 Antigravity CLI 安装脚本..."
curl -fsSL "https://antigravity.google/cli/install.sh" -o "$TMP_SCRIPT"
bash "$TMP_SCRIPT" --dir "$TARGET_DIR"

if [ -x "$TARGET_DIR/agy" ]; then
  echo "✓ 安装完成: $TARGET_DIR/agy"
  "$TARGET_DIR/agy" --version || true
else
  echo "✗ 未找到 $TARGET_DIR/agy" >&2
  exit 1
fi
