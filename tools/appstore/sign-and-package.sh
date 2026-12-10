#!/bin/bash
# 手工签名并打包 Mac App Store 安装包（不依赖 Xcode）。
#
#   APP_SIGN_ID="3rd Party Mac Developer Application: Name (TEAMID)" \
#   PKG_SIGN_ID="3rd Party Mac Developer Installer: Name (TEAMID)" \
#   PROFILE=~/Downloads/SysPeek_Mac_App_Store.provisionprofile \
#   ENTITLEMENTS=tools/appstore/appstore.entitlements \
#   KEYCHAIN=/tmp/asc/signing.keychain-db \
#   ./tools/appstore/sign-and-package.sh build/SysPeek-AppStore.app dist/SysPeek-1.5.2-appstore.pkg
#
# 说明：
#   * KEYCHAIN 必须是"密码已知"的独立钥匙串，否则 codesign 会卡在钥匙串授权弹窗。
#     创建方法见 docs/appstore-release.md §1.4。
#   * productbuild / productsign 不认 --keychain，脚本会临时把钥匙串加进搜索列表。
set -euo pipefail

APP="${1:?用法: sign-and-package.sh <App.app> <out.pkg>}"
OUT="${2:?用法: sign-and-package.sh <App.app> <out.pkg>}"

APP_SIGN_ID="${APP_SIGN_ID:-}"
PKG_SIGN_ID="${PKG_SIGN_ID:-}"
PROFILE="${PROFILE:-}"
ENTITLEMENTS="${ENTITLEMENTS:-}"
KEYCHAIN="${KEYCHAIN:-}"

[ -d "$APP" ] || { echo "找不到 $APP"; exit 1; }
[ -n "$APP_SIGN_ID" ] || { echo "缺少 APP_SIGN_ID"; exit 1; }
[ -n "$PKG_SIGN_ID" ] || { echo "缺少 PKG_SIGN_ID"; exit 1; }
[ -n "$PROFILE" ] && [ -f "$PROFILE" ] || { echo "缺少 PROFILE（.provisionprofile）"; exit 1; }
[ -n "$ENTITLEMENTS" ] && [ -f "$ENTITLEMENTS" ] || { echo "缺少 ENTITLEMENTS"; exit 1; }

KC_ARGS=()
if [ -n "$KEYCHAIN" ]; then KC_ARGS=(--keychain "$KEYCHAIN"); fi

echo "==> 清理扩展属性并嵌入描述文件"
xattr -cr "$APP"
cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
chmod 644 "$APP/Contents/embedded.provisionprofile"

echo "==> 签名 App"
codesign --force --options runtime --timestamp \
  "${KC_ARGS[@]}" --entitlements "$ENTITLEMENTS" --sign "$APP_SIGN_ID" "$APP"

echo "==> 校验"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements :- "$APP" 2>/dev/null | tail -12

echo "==> 打包（未签名）"
TMP_PKG="$(mktemp -d)/unsigned.pkg"
rm -rf "$(dirname "$TMP_PKG")"/*.pkg 2>/dev/null || true
productbuild --component "$APP" /Applications "$TMP_PKG"

echo "==> 签名 pkg"
OLD_LIST="$(security list-keychains -d user | tr -d '"' | tr '\n' ' ')"
if [ -n "$KEYCHAIN" ]; then
  security list-keychains -d user -s "$KEYCHAIN" "$HOME/Library/Keychains/login.keychain-db"
fi
mkdir -p "$(dirname "$OUT")"
productsign --sign "$PKG_SIGN_ID" "$TMP_PKG" "$OUT"
# shellcheck disable=SC2086
if [ -n "$KEYCHAIN" ]; then security list-keychains -d user -s $OLD_LIST; fi

echo "==> 检查签名"
pkgutil --check-signature "$OUT"
ls -lh "$OUT"
echo "完成: $OUT"
