<img src="docs/icon.png" width="88" align="right" alt="SysPeek 图标" />

# SysPeek 上架 App Store 实操手册

本文记录 **2026-12-10 首次上架 SysPeek 1.5.2（build 21）的完整过程**，包含所有可复用的命令、接口调用和踩过的坑。目标是：换一个窗口、换一台 Mac，照着做也能把包传上去并提交审核。

适用对象：没有 Xcode、没有 GUI 的自动化环境（本机是 macOS + Command Line Tools + Google Chrome）。

相关文档：[README.md](README.md) · [TECHNICAL.md](TECHNICAL.md) · [CHANGELOG.md](CHANGELOG.md)

---

## 0. 结论先看

| 环节 | 常规做法 | 本文做法（无 Xcode / 无 Transporter） |
| --- | --- | --- |
| 填元数据 | 手动点 ASC | Chrome DevTools Protocol 驱动真实浏览器 |
| 签名 | Xcode 自动签名 | `openssl` 生成 CSR + 开发者后台建证书 + `codesign` |
| 打包 | `xcodebuild -exportArchive` | `productbuild` + `productsign` |
| 上传 | Transporter / altool | **App Store Connect REST API `buildUploads`** |
| 提交 | 手动 | CDP 点击 |

最终构建状态：`processingState = VALID`，0 错误 0 警告，3 分钟内处理完成。

---

## 1. 一次性准备

### 1.1 账号与协议

1. 登录 <https://appstoreconnect.apple.com/>（个人开发者账号同样可用）。
2. **必须先接受《Apple Developer Program 许可协议》**，否则证书、标识符、描述文件页面全部报 *Access Unavailable*。
   - 入口：<https://developer.apple.com/account> 顶部黄色横幅 →「查看并同意」→ 勾选 →「同意」。
   - 这是账户持有人的法律行为，需本人授权。
3. 团队信息：`Team ID`（本账号为 `5JJTMSTZVG`）、`Issuer ID`（ASC → 用户和访问 → 集成）。

### 1.2 注册 Bundle ID

门户 → Certificates, Identifiers & Profiles → Identifiers → `+` → App IDs → App：

- Description：`SysPeek`
- Bundle ID：`com.deepseek.syspeek`（Explicit）
- Capabilities：**一个都不要勾**（沙盒不需要 capability，App Sandbox 是 entitlement 不是 capability）

### 1.3 创建 App 记录

ASC → App → `+` → 新建 App：

- 平台：macOS
- 名称：`SysPeek`（全站唯一，被占用会在这里报错）
- 主要语言：简体中文
- 套装 ID：选刚注册的
- SKU：`SYSPEEK-MAC-001`（自己定，不可改）
- 用户访问权限：完全访问权限

创建后得到 `Apple ID`（本 App 为 `6845323072`），后续 API 里的 `app` 就是它。

### 1.4 证书（两枚，缺一不可）

Mac App Store 需要「应用签名」和「安装包签名」两套证书：

| 用途 | 证书类型 | 本机显示名 |
| --- | --- | --- |
| 签 `.app` | Mac App Distribution | `3rd Party Mac Developer Application: min liu (5JJTMSTZVG)` |
| 签 `.pkg` | Mac Installer Distribution | `3rd Party Mac Developer Installer: min liu (5JJTMSTZVG)` |

生成方式（无需钥匙串图形界面）：

```bash
# 1) 本地生成私钥与 CSR
openssl genrsa -out key.pem 2048
openssl req -new -key key.pem -out SysPeek.certSigningRequest \
  -subj "/CN=Min Liu/emailAddress=you@example.com/C=CN"

# 2) 门户 → Certificates → + → 选类型 → 上传 CSR → 下载 .cer
#    注意：CSR 可以复用，两枚证书用同一份即可

# 3) .cer → p12（把证书和刚生成的私钥装到一起）
openssl x509 -inform DER -in mac_app.cer -out cert.pem
openssl pkcs12 -export -inkey key.pem -in cert.pem -out SysPeek.p12 -passout pass:syspeek
```

**关键坑：`codesign` 会卡在钥匙串授权弹窗上，永久等待。** 解决办法是建一个密码已知的**独立钥匙串**，把身份装进去：

```bash
KC=/tmp/asc/signing.keychain-db
security create-keychain -p syspeek "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p syspeek "$KC"

security import SysPeek.p12        -k "$KC" -P syspeek -T /usr/bin/codesign -T /usr/bin/productsign
security import Installer.p12      -k "$KC" -P syspeek -T /usr/bin/codesign -T /usr/bin/productsign

# 中间证书也必须导入，否则身份显示为 0 valid identities
curl -sSL -o AppleWWDRCAG3.cer https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer
security import AppleWWDRCAG3.cer  -k "$KC" -T /usr/bin/codesign

# 允许无提示访问私钥
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k syspeek "$KC"

security find-identity -v -p codesigning "$KC"   # 应看到 1 valid identity
```

### 1.5 描述文件（Mac App Store）

门户 → Profiles → `+` → Distribution → **Mac App Store** → 选 App ID → 勾选 Mac App Distribution 证书 → 命名 `SysPeek Mac App Store` → 下载 `.provisionprofile`。

### 1.6 App Store Connect API 密钥

ASC → 用户和访问 → 集成 → App Store Connect API：

1. 首次需要「请求访问」→ 勾选条款 → 提交（通常立即通过）。
2. 生成 API 密钥 → 名称随意 → **访问级别选「管理」**（`App 管理` 也能传包，但管理最省事）。
3. **密钥只能下载一次**，保存为 `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8`（`chmod 600`）。

记下 `KEY_ID`（10 位）和 `Issuer ID`（UUID）。这套凭据可以上传构建、查构建状态、操作 TestFlight，全程不需要 Apple ID 密码和双重验证。

---

## 2. 构建、签名、打包

### 2.1 编译（App Store 版）

`build-appstore.sh` 会用 `-DAPP_STORE` 编译，沙盒下不可用的进程排行/图标在编译期被剔除：

```bash
CODE_SIGN_IDENTITY="3rd Party Mac Developer Application: min liu (5JJTMSTZVG)" ./build-appstore.sh
```

⚠️ 如果钥匙串没按 1.4 处理，脚本会停在 `codesign` 那一步不动（不是编译慢）。建议直接用下面的手工流程。

### 2.2 手工签名 + 打包（推荐）

```bash
APP=build/SysPeek-AppStore.app
KC=/tmp/asc/signing.keychain-db

# 1) 嵌入描述文件
cp ~/Downloads/SysPeek_Mac_App_Store.provisionprofile "$APP/Contents/embedded.provisionprofile"
chmod 644 "$APP/Contents/embedded.provisionprofile"
xattr -cr "$APP"

# 2) 签名 App（entitlements 要合并描述文件里的三项）
codesign --keychain "$KC" --force --options runtime \
  --entitlements /tmp/asc/appstore.entitlements \
  --sign "3rd Party Mac Developer Application: min liu (5JJTMSTZVG)" \
  --timestamp "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"

# 3) 打 pkg（先不带签名，因为 productbuild 会忽略 --keychain）
productbuild --component "$APP" /Applications /tmp/asc/pkg/unsigned.pkg

# 4) 签 pkg（这一步依赖钥匙串在搜索列表里，见下）
productsign --sign "3rd Party Mac Developer Installer: min liu (5JJTMSTZVG)" \
  /tmp/asc/pkg/unsigned.pkg dist/SysPeek-1.5.2-appstore.pkg

pkgutil --check-signature dist/SysPeek-1.5.2-appstore.pkg
```

`appstore.entitlements`（模板见 `tools/appstore/appstore.entitlements.example`；必须三项，缺 `application-identifier` 会被拒）：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.application-identifier</key>
  <string>5JJTMSTZVG.com.deepseek.syspeek</string>
  <key>com.apple.developer.team-identifier</key>
  <string>5JJTMSTZVG</string>
  <key>com.apple.security.app-sandbox</key>
  <true/>
</dict>
</plist>
```

**`productbuild` / `productsign` 不认 `--keychain` 参数**，必须把钥匙串临时加进搜索列表：

```bash
security list-keychains -d user -s /tmp/asc/signing.keychain-db "$HOME/Library/Keychains/login.keychain-db"
# ...打包...
security list-keychains -d user -s "$HOME/Library/Keychains/login.keychain-db"   # 用完恢复
```

### 2.3 验证签名正确性

```bash
codesign -d --entitlements :- "$APP"          # 三项都在
codesign --verify --deep --strict "$APP"      # valid on disk
nm -u "$APP/Contents/MacOS/SysPeek" | grep -E 'proc_listallpids|proc_pidpath' || echo "排行 API 已被剔除"
```

### 2.4 本地无法启动是正常的

用 Mac App Store 描述文件签出来的包**在非商店环境启动会失败**：

```
error Domain=RBSRequestErrorDomain Code=5 "Launch failed."
NSPOSIXErrorDomain Code=163
```

这不是包坏了。要验证运行时行为，临时用 ad-hoc + 只带 `app-sandbox` 签名再启动：

```bash
cp -R "$APP" /tmp/test.app
codesign --force --sign - --options runtime \
  --entitlements Resources/SysPeek.entitlements /tmp/test.app
open /tmp/test.app     # 能起来就说明沙盒逻辑没问题
```

（带上 `application-identifier` 的 ad-hoc 包反而起不来——那是正常的。）

---

## 3. 上传构建：走 REST API，绕开 Transporter

### 3.1 为什么不用 Transporter

- `mas install 1450874784` 需要 `sudo` 密码；
- App Store 里点「获取」只弹「取消」，报 *无法使用此 Apple 账户重新下载该项目*（购买记录归属别的 Apple ID）；
- 没装 Xcode 就没有 `xcrun altool` / `xcrun iTMSTransporter`。

WWDC25 起 App Store Connect API 直接支持二进制上传，纯 HTTPS，只需要 API 密钥。

### 3.2 鉴权：ES256 JWT

```js
// header: { alg: "ES256", kid: KEY_ID, typ: "JWT" }
// payload: { iss: ISSUER_ID, iat: now, exp: now + 600, aud: "appstoreconnect-v1" }
```

注意 ECDSA 签名要用 **raw R||S（64 字节）**，不是 DER——Node 的 `crypto.sign` 默认输出 DER，需要转换（见 `tools/appstore/asc.mjs`）。

### 3.3 三步上传（可直接抄）

```
POST /v1/buildUploads
{
  "data": {
    "type": "buildUploads",
    "attributes": {
      "cfBundleShortVersionString": "1.5.2",
      "cfBundleVersion": "21",
      "platform": "MAC_OS"
    },
    "relationships": { "app": { "data": { "type": "apps", "id": "6845323072" } } }
  }
}
→ 201, data.id = <buildUploadId>, state = AWAITING_UPLOAD
```

三个字段**都是必填**，缺一个就 409。`platform` 取值：`IOS` / `MAC_OS` / `TV_OS` / `VISION_OS`。

```
POST /v1/buildUploadFiles
{
  "data": {
    "type": "buildUploadFiles",
    "attributes": {
      "fileName": "SysPeek-1.5.2.pkg",
      "fileSize": 338564,
      "assetType": "ASSET",
      "uti": "com.apple.pkg"
    },
    "relationships": { "buildUpload": { "data": { "type": "buildUploads", "id": "<buildUploadId>" } } }
  }
}
→ 201, data.attributes.uploadOperations = [{ method, url, offset, length, requestHeaders }]
```

`uti` 只接受这几个值：`com.apple.ipa`、`com.apple.pkg`、`com.apple.binary-property-list`、`com.apple.xml-property-list`、`com.pkware.zip-archive`。

```
PUT <uploadOperations[i].url>
  headers: 原样使用 requestHeaders（只有 Content-Type: application/octet-stream）
  body:    pkg 字节流 [offset, offset+length)
→ 200
```

**不要给预签名 URL 加 `Authorization`**，它自带签名。

```
PATCH /v1/buildUploadFiles/<fileId>
{ "data": { "type": "buildUploadFiles", "id": "<fileId>", "attributes": { "uploaded": true } } }
→ 200, assetDeliveryState.state = COMPLETE
```

⚠️ **这是本次最大的坑**：`PATCH /v1/buildUploads/<buildUploadId>` 会返回 403 `The resource 'buildUploads' does not allow 'UPDATE'`，正确做法是 PATCH **file** 资源。

### 3.4 等待处理

```bash
# 上传任务状态，通常 3–10 分钟
GET /v1/buildUploads/<buildUploadId>
  → state.state: AWAITING_UPLOAD → PROCESSING → COMPLETE

# 构建是否可提交
GET /v1/builds?filter[app]=6845323072&fields[builds]=version,processingState,uploadedDate&sort=-uploadedDate
  → processingState: PROCESSING → VALID
```

`VALID` 才可以在 ASC 里选中；`INVALID` 时看 `state.errors`，常见是 ITMS-90xxx。

---

## 4. 在 ASC 里填元数据

### 4.1 必填清单（macOS）

| 区块 | 字段 | 本次填写 |
| --- | --- | --- |
| App 信息 | 名称 / 副标题 | `SysPeek` / `菜单栏系统监控，一眼看清` |
| App 信息 | 主要类别 | 工具（`UTILITIES`） |
| App 信息 | 内容版权 | 「否，此 App 不包含、显示或访问第三方内容。」 |
| App 信息 | 年龄分级 | 全部选「无 / 否」→ 4+ |
| 版本页 | 推广文本 / 描述 / 关键词 | 见 §4.3 |
| 版本页 | 技术支持网址 | `https://github.com/liumin1128/SysPeek` |
| 版本页 | 版本 / 版权 | `1.5.2` / `2026 刘敏` |
| 版本页 | 构建版本 | 选中刚上传的 build |
| 版本页 | App 审核信息 | 联系人 + 备注（见 §4.4） |
| App 隐私 | 隐私政策网址 + 数据收集 | GitHub 上的 `PRIVACY.md` + 「未收集数据」→ 发布 |
| 价格与销售范围 | 定价 / 供应情况 | 免费 / 所有 175 个国家或地区 |
| App 合规 | 安全评估 / AIGC / DSA | 见 §4.5 |

### 4.2 两个隐性阻塞

- **内容版权没设，`添加以供审核`会报红**：*你必须在 App 信息中设置内容版权信息*。设置后必须再点一次页面上的「保存」，只点弹窗的「完成」不够。
- **「需要登录」复选框**默认是勾上的。App 不需要账号时必须手动取消，否则审核员会找你要测试账号。

### 4.3 文案（可直接复用）

- **副标题**：菜单栏系统监控，一眼看清
- **关键词**：`系统监控,CPU,内存,网速,菜单栏,状态栏,磁盘,性能,监视器,监控`
- **推广文本**：菜单栏里的系统监控：CPU、内存、磁盘、网络，一行看完。原生 Swift，体积不到 1 MB，零第三方依赖，不收集任何数据。
- **描述**：见本次提交文本，结构为「状态栏 / 主面板 / 轻是设计目标 / 原生体验 / 隐私 / 关于这一版」，末尾必须说明 **App Store 版不含进程排行与图标**（沙盒限制），否则可能与截图/审核预期不符。

### 4.4 审核备注模板

```
SysPeek 是一个纯菜单栏应用（LSUIElement = true），没有 Dock 图标，也没有主窗口。

审核时如何打开界面：
1. 安装并启动后，在屏幕右上角菜单栏找到 SysPeek 图标。
2. 左键点击图标：打开监控面板。
3. 右键点击图标：打开菜单（设置 / 登录时启动 / 关于 / 退出）。
4. 面板右下角齿轮：打开设置面板。

说明：
· App Store 版本运行在 App Sandbox 中，按沙盒限制移除了进程级排行与应用图标。
· 应用不联网、不收集数据，无需登录，因此没有测试账号。
· 首次启动不会弹窗、不申请任何权限；登录项开关由用户手动开启（SMAppService）。
```

### 4.5 合规三项（中国大陆 / 欧盟）

ASC → App 合规：

| 项 | 选择 | 说明 |
| --- | --- | --- |
| 安全评估（中国大陆） | 否 | 不含端到端加密通信 / AIGC 分发 |
| 人工智能生成内容（中国大陆） | 否 | 不提供 AIGC 服务 |
| 数字服务法（欧盟） | 我不是 DSA 所定义的交易商 | 免费开源、个人开发者；选了之后无需展示联系信息 |

不填这些，欧盟/中国大陆分发会被卡或下架。ICP 备案号是选填，本次未填。

---

## 5. 提交审核

1. 版本页 → 「添加构建版本」→ 勾选 build → 「完成」。
2. 右上角「添加以供审核」→ 版本状态变成 *可供审核*。
3. App 审核 → 草稿提交 →「提交以供审核」。
4. 状态变为 *等待审核*，苹果发邮件通知结果（通常 1–3 天，节假日更久）。

本次选择了 **手动发布**：审核通过后需要到 ASC 手动点发布，留最后一道闸。

---

## 6. 浏览器自动化（CDP）要点

所有 ASC 操作都是通过 Chrome DevTools Protocol 完成的，脚本见 `tools/appstore/cdp.mjs` 与 `tools/appstore/ui.mjs`。

### 6.1 启动带调试端口的 Chrome

Chrome 136+ **禁止在默认配置目录上开调试端口**，必须复制一份配置：

```bash
rsync -a \
  --exclude 'Default/Cache' --exclude 'Default/Code Cache' --exclude 'Default/GPUCache' \
  --exclude 'Default/Service Worker/CacheStorage' --exclude 'GraphiteDawnCache' \
  --exclude 'GrShaderCache' --exclude 'Crashpad' --exclude 'BrowserMetrics*' \
  "$HOME/Library/Application Support/Google/Chrome/" "$HOME/.dsh-chrome-profile/"

"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --user-data-dir="$HOME/.dsh-chrome-profile" \
  --remote-debugging-port=9222 --remote-allow-origins=* \
  --no-first-run --restore-last-session \
  "https://appstoreconnect.apple.com/"
```

复制过去的配置**不含会话 cookie**，需要在弹出的窗口里重新登录一次（Apple ID + 双重验证）。登录后配置文件可复用，下次直接启动即可。

### 6.2 必踩的五个坑

| 现象 | 原因 | 解决 |
| --- | --- | --- |
| `Page.navigate` / `Runtime.evaluate` 永久挂起 | 页面有未保存改动，浏览器弹了「离开此网站？」原生对话框，**渲染进程被阻塞** | 先 `Page.enable`，把 `Page.javascriptDialogOpening` 事件自动 `Page.handleJavaScriptDialog{accept:true}`；卡住时新连一次直接发 `handleJavaScriptDialog` |
| 页面只剩侧边栏，正文空白 | ASC 的 Service Worker 缓存坏了 | `navigator.serviceWorker.getRegistrations()` 全部 unregister + 清 `caches` + `Network.clearBrowserCache` + `Page.reload{ignoreCache:true}` |
| `Page.captureScreenshot` 超时 | 新开的标签在后台，不渲染 | 先 `Target.activateTarget`（用 `/json/version` 拿 browser 级 ws）再 `Page.bringToFront` |
| 填了值但保存后丢失 | React 受控组件只认原生 setter + input/change 事件 | `Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el, v)` 再 `dispatchEvent(new Event('input',{bubbles:true}))` |
| 按钮点了没反应 | ASC 大量按钮忽略 `el.click()` | 用 `Input.dispatchMouseEvent` 在 `getBoundingClientRect()` 中心发真实的按下/抬起 |

补充技巧：

- 单选组（如安全评估的「是/否」）点 `input` 有时不触发 React，改成**真实点击 `label`**。
- `react-select`（选 App ID、选角色）：`focus()` 隐藏输入框 → `Input.insertText` → 点 `li[role=menuitem]` 里的 `button`。
- 弹窗按钮要限定作用域：`#_m_modal button` / `.tb-modal button`，否则会点到背景页面的同名按钮。
- 语言/类别等原生 `<select>`：用 `HTMLSelectElement.prototype.value` 的 setter + `change` 事件。

---

## 7. 截图制作

### 7.1 从源码渲染真实界面（不要截图屏幕）

直发版带调试 CLI，但会显示进程排行（App Store 版没有，截图会与包不一致）。正确做法是编译一个 **App Store 行为 + 调试入口** 的临时二进制：

```bash
swiftc -O -whole-module-optimization -swift-version 5 \
  -target arm64-apple-macosx13.0 -module-name SysPeek \
  -DAPP_STORE -DDEBUG Sources/*.swift -o /tmp/syspeek-asc-preview

/tmp/syspeek-asc-preview --render-preview out-dark.png --dark
/tmp/syspeek-asc-preview --render-settings out-settings.png --dark
/tmp/syspeek-asc-preview --render-status out-status.png
```

输出是 @2x PNG（面板 688×1100），比屏幕截图更干净，也不受壁纸/分辨率影响。

### 7.2 排版成 1440×900

脚本：`tools/appstore/make_shots.py`。要点：

- 允许的尺寸：`2880×1800`、`2560×1600`、`1440×900`、`1280×800`；选 1440×900 画质最稳。
- 文字画在 3× 图层上再 LANCZOS 缩小，边缘才锐利；面板按 0.7× 左右缩小，不要放大。
- PIL 的 `ImageDraw` 在 RGBA 画布上**直接画半透明颜色会覆盖 alpha 而不是混合**，必须画到独立图层再 `alpha_composite`，否则会出现惨白描边。
- 中文用 `Hiragino Sans GB`（本机无 PingFang 时），拉丁字母可用 `SFNS.ttf`。

本次 4 张：主面板概览、状态栏特写、设置页、浅色模式；已随包提交并存档在 `docs/appstore/`。

---

## 8. 检查表（下次发版照这个顺序）

```text
□ 改 Info.plist：CFBundleShortVersionString / CFBundleVersion（必须比上一版大）
□ -DAPP_STORE 编译并跑一遍 --self-test（如有）
□ 用 appstore.entitlements 签名，verify 通过
□ productbuild + productsign 出 pkg，pkgutil --check-signature 通过
□ API：buildUploads → buildUploadFiles → PUT → PATCH uploaded:true
□ 轮询到 processingState = VALID
□ ASC：版本页填「新功能」/ 更新描述 → 添加构建版本
□ 打包截图（如 UI 有变化）→ 上传
□ 出口合规：Info.plist 带 ITSAppUsesNonExemptEncryption=false 可免问
□ 添加以供审核 → 提交以供审核
□ 审核通过 → 手动发布
```

`build` 号每次上传都必须递增，重复号会报 **ITMS-90189 Redundant binary upload**。

---

## 9. 附：脚本清单

| 文件 | 作用 |
| --- | --- |
| `tools/appstore/cdp.mjs` | 极简 CDP 客户端（连接、求值、截图、窗口尺寸、对话框自动处理） |
| `tools/appstore/ui.mjs` | 更高层封装（按文本点击、真实鼠标点击、填 React 输入框、上传文件） |
| `tools/appstore/asc.mjs` | App Store Connect API 客户端（ES256 JWT + GET/POST/PATCH） |
| `tools/appstore/upload-build.mjs` | 一条命令完成 buildUploads → 上传 → 标记完成 → 轮询 |
| `tools/appstore/make_shots.py` | 把 `--render-*` 输出排版成 1440×900 商店截图 |
| `tools/appstore/sign-and-package.sh` | 手工签名 + 打包 pkg（含钥匙串处理） |

用法示例：

```bash
# 上传并等待处理完成
node tools/appstore/upload-build.mjs \
  --pkg dist/SysPeek-1.5.2-appstore.pkg \
  --app 6845323072 \
  --version 1.5.2 --build 21
```

凭据从环境变量读取：`ASC_KEY_ID`、`ASC_ISSUER`、`ASC_KEY_PATH`（默认 `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8`）。

> 文档里不保存任何私钥。`.p8`、`.p12`、描述文件都属于敏感文件，不要提交进仓库。
