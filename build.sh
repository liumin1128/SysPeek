#!/bin/bash
# 构建 SysPeek.app（不需要 Xcode 工程，命令行即可）
#
# 直发版（GitHub）:  ./build.sh                      → build/SysPeek.app
# App Store 版:      ./build-appstore.sh             → build/SysPeek-AppStore.app
#                    APP_STORE=1 ./build.sh
#
# 可选的签名身份：
#   CODE_SIGN_IDENTITY="Apple Distribution: ..." ./build-appstore.sh
#   默认 ad-hoc（-），用于本机验证 Hardened Runtime + App Sandbox。
set -euo pipefail
cd "$(dirname "$0")"

APP_STORE="${APP_STORE:-0}"
BUNDLE_ID="com.deepseek.syspeek"
MIN_MACOS="13.0"
ARCH="$(uname -m)"
SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-${APP_STORE_IDENTITY:--}}"

if [ "$APP_STORE" = "1" ]; then
  APP="build/SysPeek-AppStore.app"
  SWIFT_FLAGS=(-DAPP_STORE)
  echo "==> 构建 App Store 版（App Sandbox + Hardened Runtime）"
else
  APP="build/SysPeek.app"
  # 直发版保留 --self-test / --render-* 调试入口（main.swift 内由 #if DEBUG 包裹）。
  SWIFT_FLAGS=(-DDEBUG)
  echo "==> 构建直发版（含调试 CLI）"
fi

if [ "$SIGN_IDENTITY" = "-" ]; then
  TIMESTAMP_FLAG="--timestamp=none"
else
  TIMESTAMP_FLAG="--timestamp"
fi

echo "==> 清理旧构建"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 (${ARCH} / macOS ${MIN_MACOS})"
swiftc \
  -O \
  -whole-module-optimization \
  -swift-version 5 \
  -target "${ARCH}-apple-macosx${MIN_MACOS}" \
  -module-name SysPeek \
  "${SWIFT_FLAGS[@]}" \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/SysPeek"

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/PrivacyInfo.xcprivacy"

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

echo "==> 代码签名 (${SIGN_IDENTITY})"
if [ "$APP_STORE" = "1" ] && [ "$SIGN_IDENTITY" = "-" ]; then
  echo "    注意: 当前为 ad-hoc 签名，仅用于本机验证；正式上架请设置 CODE_SIGN_IDENTITY"
fi
if [ "$APP_STORE" = "1" ]; then
  codesign \
    --force \
    --sign "$SIGN_IDENTITY" \
    --options runtime \
    --entitlements Resources/SysPeek.entitlements \
    "$TIMESTAMP_FLAG" \
    "$APP" >/dev/null
else
  codesign \
    --force \
    --sign "$SIGN_IDENTITY" \
    "$TIMESTAMP_FLAG" \
    "$APP" >/dev/null
fi

echo "==> 完成: $APP"
if [ "$APP_STORE" = "1" ]; then
  echo "沙盒验证: codesign -d --entitlements :- \"$APP\""
  echo "符号检查: nm -u \"$APP/Contents/MacOS/SysPeek\" | grep -E 'proc_(listallpids|pid_rusage|pidpath)' || true"
  echo "运行: open \"$APP\""
else
  echo "运行: open \"$APP\""
  echo "自检: \"$APP/Contents/MacOS/SysPeek\" --self-test"
fi
