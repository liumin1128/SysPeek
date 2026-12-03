#!/bin/bash
# 构建 SysPeek.app（不需要 Xcode 工程，命令行即可）
set -euo pipefail
cd "$(dirname "$0")"

APP="build/SysPeek.app"
BUNDLE_ID="com.deepseek.syspeek"
MIN_MACOS="13.0"
ARCH="$(uname -m)"

echo "==> 清理旧构建"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 (arm64 / macOS $MIN_MACOS)"
swiftc \
  -O \
  -swift-version 5 \
  -target "${ARCH}-apple-macosx${MIN_MACOS}" \
  -module-name SysPeek \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/SysPeek"

cp Info.plist "$APP/Contents/Info.plist"

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

echo "==> 代码签名 (ad-hoc)"
codesign --force --sign - --timestamp=none "$APP" >/dev/null

echo "==> 完成: $APP"
echo "运行: open \"$APP\""
echo "自检: \"$APP/Contents/MacOS/SysPeek\" --self-test"
