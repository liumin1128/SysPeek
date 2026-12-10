<img src="docs/icon.png" width="88" align="right" alt="SysPeek 图标" />

# SysPeek

**轻量级 macOS 菜单栏系统监控。** 纯原生 **Swift + AppKit**，零第三方依赖；macOS 26+ 面板使用系统材质。

`macOS 13+` · `Apple Silicon` · `Swift 5` · `740 KB` · `MIT`

[下载最新版](https://github.com/liumin1128/SysPeek/releases/latest) · [技术说明](TECHNICAL.md) · [变更记录](CHANGELOG.md) · [上架手册](docs/appstore-release.md)

## 状态栏

<img src="docs/status-preview.png" width="720" alt="SysPeek 状态栏示意" />

菜单栏组件可自由拖拽、排序和移除；未启用的组件不会采样。

- CPU 百分比 / 折线 / 每核柱状
- 内存使用率 / 折线
- 网络上行 / 下行
- 固定宽度模板图，数值变化不会导致状态栏跳动

## 主面板

<img src="docs/preview-expanded-dark.png" width="440" alt="SysPeek 主面板（排行展开）" />

<sub>截图为经典自绘背景；macOS 26+ 的面板背景由系统 popover 材质提供。</sub>

- **CPU**：总占用、逐核柱状、用户/系统占比、负载
- **内存**：应用 / 联动 / 压缩 / 缓存堆叠条，swap，内存压力
- **进程排行**：点击「最忙 / 最大」展开，最多 3 / 5 / 8 / 10 行；CPU、内存两张卡片独立展开
- **应用图标**：直发版在排行展开时为进程显示应用图标；图标在后台串行解析，主线程只做赋值
- **磁盘 / 网络**：拆成两张卡片；网络包含以水平中轴为中心的上行红色 / 下行青色对向柱图，固定 60 个槽位
- **按需采样**：排行开关关闭时不调用任何 libproc API；面板高度只在开关、数量、展开状态变化时重算

## 双构建

同一个源码树可以产出两种包：

| | 直发版（GitHub） | App Store 版 |
| --- | --- | --- |
| 编译宏 | 无（调试 CLI 用 `-DDEBUG`） | `-DAPP_STORE` |
| CPU / 内存进程排行 | 有 | 整体编译掉 |
| 进程应用图标 | 有 | 整体编译掉 |
| 状态栏 / 磁盘 / 网络 | 有 | 有 |
| 登录自启 | `SMAppService.mainApp` | 同 |
| 签名 | ad-hoc（现状） | App Store 签名 + Hardened Runtime + App Sandbox |
| 隐私清单 | 打包 | 必须打包 |
| 最低系统 | macOS 13 | macOS 13 |
| 调试 CLI | `--self-test` / `--render-*` / `--benchmark` | 编译期剥离 |

```bash
# 直发版：build/SysPeek.app
./build.sh

# App Store 版：build/SysPeek-AppStore.app
./build-appstore.sh
# 等价于 APP_STORE=1 ./build.sh

# 指定签名身份（真实分发时）
CODE_SIGN_IDENTITY="Apple Distribution: Your Team (TEAMID)" ./build-appstore.sh
```

App Store 版默认使用 ad-hoc 签名，只用于本机验证 Hardened Runtime + App Sandbox；正式上架需要在 Xcode / Transporter 流程中替换为 Apple Distribution 签名并附带 provisioning profile。

## 功能

- **CPU**：总占用、逐核柱状、用户/系统占比、负载、最忙进程
- **内存**：应用 / 联动 / 压缩 / 缓存堆叠条，swap，内存压力，最大内存进程
- **磁盘 / 网络**：剩余容量、使用率、实时上下行、水平中轴对向柱图
- **进程排行**：点击展开；默认 5 行，可在设置中选择 3 / 5 / 8 / 10；关闭后不扫描进程
- **状态栏**：组件自由组合、拖拽排序、固定宽度、1 / 2 / 5 秒刷新
- **性能**：进程扫描按核心并行（最多 8 路），单轮约 0.7–1.4 ms；面板每个 tick 不重算高度
- **原生体验**：macOS 26+ 面板系统材质、深色/浅色自适应、无 Dock 图标、登录自启、零第三方依赖
- **合规**：`PrivacyInfo.xcprivacy`、Hardened Runtime、App Sandbox、SMAppService

## 安装

### 下载

1. 打开 [最新 Release](https://github.com/liumin1128/SysPeek/releases/latest)，下载 `SysPeek-1.5.2-macOS-arm64.zip`
2. 解压后把 `SysPeek.app` 拖到 `~/Applications` 或 `/Applications`
3. 首次启动如被 Gatekeeper 拦截：macOS 14 及更早右键 → **打开**；macOS 15 及以后到 **系统设置 → 隐私与安全性 → 仍要打开**（ad-hoc 签名，未做公证）

发布包为 **Apple Silicon (arm64)**，最低 macOS 13。

### 从源码构建

```bash
git clone https://github.com/liumin1128/SysPeek.git
cd SysPeek
./build.sh
open build/SysPeek.app
```

或安装到当前用户目录：

```bash
./install.sh
```

只依赖 Xcode Command Line Tools，不需要完整 Xcode 工程。

## 使用

- **左键**状态栏图标：打开/关闭监控面板
- **右键**状态栏图标：设置、登录自启、关于、退出
- **面板右下角齿轮**：打开设置
- **设置面板**：从「备选区」拖到「显示区」添加，拖动排序，拖回备选区移除
- **主面板排行**：设置里开启后，点击 CPU 的「最忙」或内存的「最大」行展开；两张卡片各自独立

## 性能

在 Apple M5 Pro / macOS 27.2.1 / 15 核上实测，1 秒刷新：

| 场景 | CPU（单核） | RSS |
| --- | --- | --- |
| 全部组件关闭、面板关闭 | 0.00% | — |
| 默认 6 个组件、面板关闭 | 0.80% | 91 MB |
| 面板打开、排行关闭 | 1.20% | 117 MB |
| 面板打开、排行开启 | 1.15% | 118 MB |
| App Store 版面板打开 | 1.00% | 107 MB |

进程扫描（排行开启、5 行）：

- 单轮 **0.7–1.4 ms**（3 轮均值；冷唤醒首轮偶有抖动）
- `proc_pidpath` 首轮 7–8 次，稳定后 0–2 次（120 秒名字缓存；上限 `2 × N = 10`）
- 首次展开排行主线程耗时 **约 0.3 ms**（后台图标解析不计入）
- 面板 50 个 tick：`preferredSize` 重算 **0 次**
- 状态栏 50 帧（相同内容）：位图首次分配 1 次，之后新增 **0 次**；绘制 1 次，缓存命中 49 次
- 状态栏 50 帧（内容持续变化）：位图仍只分配 1 次，绘制 50 次，之后新增 **0 次**

App 体积 **740 KB**（未压缩 bundle），发布 zip 约 **355 KB**。更完整的指标口径、采样策略、双构建与性能说明见 [技术说明](TECHNICAL.md)。

## 已知限制

- 进程级统计只能读取同用户进程，`WindowServer` 等 root 进程不可见；整机 CPU / 内存总量不受影响
- **App Store 版不包含进程排行和应用图标**：沙盒下 libproc 受限，相关扫描、图标解析和 UI 在编译期整体剔除；CPU / 内存卡片到「负载 / 交换」行为止
- App Store 版本地构建默认 ad-hoc 签名；正式签名、公证和 Transporter 上传不在脚本范围内
- 暂不包含温度、风扇、GPU、电池
- 当前 Release 为 arm64，未提供 Intel / 通用二进制

## License

MIT
