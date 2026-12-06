#!/bin/bash
# 安装到当前用户的 ~/Applications（无需 sudo）
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

DEST="$HOME/Applications/SysPeek.app"
if [[ "$DEST" != "$HOME/Applications/SysPeek.app" ]]; then
  echo "拒绝写入异常路径" >&2
  exit 1
fi

mkdir -p "$HOME/Applications"
pkill -x SysPeek 2>/dev/null || true
sleep 0.3
rm -rf "$DEST"
cp -R "build/SysPeek.app" "$DEST"
open "$DEST"

echo "已安装并启动: $DEST"
echo "登录自启使用 macOS SMAppService；旧 LaunchAgent 会在首次启动时自动清理。"
