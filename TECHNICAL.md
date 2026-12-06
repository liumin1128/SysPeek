<img src="docs/icon.png" width="92" align="right" alt="SysPeek 图标" />

# SysPeek 技术说明

本文保留完整的功能细节、指标口径、性能数据和实现说明。简洁版见 [README.md](README.md)。

当前版本 **1.5.2**：主面板新增可展开的 CPU / 内存进程排行、应用图标、磁盘 / 网络拆卡和水平中轴对向网络柱图；采样与 UI 刷新做了系统性性能修复；新增直发版 / App Store 双构建，App Store 版在编译期整体剔除排行与图标，并启用 App Sandbox + Hardened Runtime + 隐私清单。

![状态栏示意](docs/status-preview.png)

## 结论：可行，而且已经做完

macOS 的公开 API 足以完成全部需求，不需要 root、辅助功能、屏幕录制或任何 TCC 权限：

| 需求 | 实现方式 | 结论 |
| --- | --- | --- |
| 常驻状态栏 | `NSStatusItem` + 自绘固定宽度 `NSImage` | 稳定，宽度不随数值跳动 |
| 6 个可拖拽组件 | 显示区顺序直接映射状态栏，备选区不采样 | 可行，CPU 按需下降 |
| 设置面板 | `NSWindow` + 自定义拖放区 | 可行，实时预览、拖拽排序 |
| CPU 总/分核 | `host_processor_info` | 无权限要求 |
| 内存构成 / 压力 | `host_statistics64` + `vm.swapusage` | 无权限要求 |
| 网络上下行 | `getifaddrs` | 无权限要求 |
| 磁盘容量 | `statfs("/")` | 无权限要求 |
| 进程 CPU / 内存 | `libproc` | 只能读同用户进程，见“限制” |
| 进程应用图标 | `NSRunningApplication.icon` + 后台缓存 | 直发版可用；App Store 版编译剔除 |
| 登录自启 | `SMAppService.mainApp` | macOS 13+ 官方登录项 |
| 双构建合规 | `-DAPP_STORE` + entitlements + 隐私清单 | 已落地 |

实测环境：**macOS 27.2.1 (26B131) / Apple M5 Pro / 48 GB / 15 核**，编译目标 macOS 13+。

- App 体积 **约 740 KB**（未压缩 bundle），发布 zip 约 **355 KB**，零第三方依赖
- 全部组件关闭、面板关闭：**0.00% CPU**（定时器直接停止）
- 默认 6 个组件、面板关闭：**约 0.80% CPU**、RSS 91 MB
- 默认 6 个组件、面板打开：**约 1.15–1.20% CPU**、RSS 117–118 MB
- App Store 版面板打开：**约 1.00% CPU**、RSS 107 MB

v1.4 把状态栏字号、曲线高度、核心柱和组件间距整体放大了一档。v1.4.12 起面板背景交给 `NSPopover` 的系统材质；设置页在 v1.4.12 曾尝试 `NSVisualEffectView`，但浅色桌面下背景发灰、文字对比度不足，v1.4.13 已回滚为原来的自绘渐变。没有引入 `NSGlassEffectView`，因此最低系统仍是 macOS 13。

## 双构建

同一份源码产出两个包，差异只在编译宏和签名：

| | 直发版（GitHub） | App Store 版 |
| --- | --- | --- |
| 编译宏 | `-DDEBUG`（保留调试 CLI） | `-DAPP_STORE` |
| CPU / 内存进程排行 | 有 | **整体编译掉** |
| 进程应用图标 | 有 | **整体编译掉** |
| 状态栏 / 磁盘 / 网络 | 有 | 有 |
| 登录自启 | `SMAppService.mainApp` | 同 |
| 签名 | ad-hoc | App Store 签名 + Hardened Runtime + App Sandbox |
| 隐私清单 | 打包 | 必须打包 |
| 调试 CLI | `--self-test` / `--render-*` / `--benchmark` | 编译期剥离 |
| 产物 | `build/SysPeek.app` | `build/SysPeek-AppStore.app` |

```bash
./build.sh                    # 直发版
./build-appstore.sh           # App Store 版
APP_STORE=1 ./build.sh        # 等价
```

### 条件编译边界

- `SystemSampler.swift`：`scanProcesses`、`rusage(of:)`、`name(of:)`、上一轮 CPU 时间字典、缓存排行只存在于 `#if !APP_STORE`。App Store 版的 `sample()` 直接返回空排行；`SampleOptions.rankings` 仍保留但不会触发扫描。
- `AppIconCache.swift`、`RankingListView.swift`：整个文件 `#if !APP_STORE`。
- `PanelViewController.swift`：排行摘要行、chevron、排行列表、图标列都在 `#if !APP_STORE`；App Store 版 CPU 卡片到「负载」行、内存卡片到「交换」行为止。
- `SettingsWindowController.swift`：「主面板排行」分区只在直发版存在；局域网「网络信息」分区已移除。
- `Preferences.swift`：排行相关键只在直发版编译。
- 数据类型 `RankingOptions`、`ProcessStat`、`Snapshot.processCount` 不做条件编译，避免 `#if` 噪音；只编译掉调用与界面。
- `main.swift`：自检 / 离屏预览 / 基准测试整体在 `#if DEBUG` 内；App Store 版构建不传 `-DDEBUG`，CLI 字符串和符号一并消失。

### 签名、沙盒与隐私清单

- `Resources/SysPeek.entitlements` 只声明 `com.apple.security.app-sandbox = true`。局域网 IP 功能已移除，因此没有网络 entitlement。
- `Resources/PrivacyInfo.xcprivacy` 声明：
  - `NSPrivacyAccessedAPICategoryUserDefaults` → `CA92.1`
  - `NSPrivacyAccessedAPICategorySystemBootTime` → `35F9.1`
  - `NSPrivacyAccessedAPICategoryDiskSpace` → `E174.1`
  - 不跟踪、不收集数据；两种构建都打包。
- `build.sh` 在 App Store 模式追加：
  - `-DAPP_STORE`
  - `codesign --options runtime`
  - `--entitlements Resources/SysPeek.entitlements`
  - 真实分发时通过 `CODE_SIGN_IDENTITY` 指定 Apple Distribution 证书；默认 ad-hoc 仅用于本机验证。

验证命令：

```bash
# App Store 版二进制里不应出现 libproc 符号
nm -u build/SysPeek-AppStore.app/Contents/MacOS/SysPeek \
  | grep -E 'proc_(listallpids|pid_rusage|pidpath)' || echo "clean"

strings -a build/SysPeek-AppStore.app/Contents/MacOS/SysPeek \
  | grep -E 'proc_(listallpids|pid_rusage|pidpath)|--self-test|--render-preview' || echo "clean"

# 沙盒与 Hardened Runtime
codesign -d --entitlements :- build/SysPeek-AppStore.app
codesign -dv --verbose=4 build/SysPeek-AppStore.app 2>&1 | grep flags=

# 首次启动会创建 App Sandbox 容器
ls ~/Library/Containers/com.deepseek.syspeek
```

本机验证结果：App Store 版可正常启动，`com.apple.security.app-sandbox` 生效，二进制中查不到 `proc_listallpids` / `proc_pid_rusage` / `proc_pidpath` / `proc_name`，也无 `--self-test` / `--render-preview` 字符串。

### 登录自启迁移

`Preferences.swift` 中的 LaunchAgent 写入逻辑已替换为 `SMAppService.mainApp`：

- 菜单勾选状态来自 `SMAppService.mainApp.status`；`.enabled` 和 `.requiresApproval` 都视为开启。
- 首次启动尝试删除旧版 `~/Library/LaunchAgents/com.deepseek.syspeek.plist`；如果旧 plist 存在，调用 `register()` 迁移为 SMAppService，避免升级后静默丢失登录自启。
- App Sandbox 下真实用户目录不可写，删除会失败并记录日志；迁移标记只尝试一次，符合“沙盒内忽略失败”。
- 旧 plist 清理后，后台任务管理数据库里可能短暂保留 legacy 记录，系统会在后续刷新中清理。

## 状态栏

默认顺序如下，可以在设置里任意调换、增删：

```text
[CPU 百分比] [CPU 折线] [CPU 每核柱状] [MEM 占用百分比] [MEM 折线] [↑ 上行 / ↓ 下行]
```

| 组件 | 尺寸 | 说明 |
| --- | --- | --- |
| CPU 百分比 | 54 pt | 固定区域右对齐，`0%` 到 `100%` 都不改变宽度 |
| CPU 折线 | 40 pt | 最近 30 次采样，按窗口峰值自适应 |
| CPU 每核柱状 | 48 pt | 15 个核心并列柱，逐核占用 |
| 内存占用百分比 | 56 pt | 与面板大号已用内存一致；压力见面板底部 |
| 内存占用折线 | 40 pt | 最近 30 次使用率，固定 0–100% 比例 |
| 网络 | 50 pt | 上下两行：字体箭头 ↑/↓（10 pt bold）+ 9 pt 加粗，左对齐 |

- 状态栏图高度 **24 pt**，左右留白 4 pt；全部开启约 **331 pt**。
- 整条状态栏是一张 **2x 模板图**，深浅色菜单栏自动反色，不会出现白底白字。
- v1.5 状态栏使用可复用画布：`NSBitmapImageRep` 只在尺寸变化时重新分配；内容指纹相同则直接复用上一帧，`NSImage` 包装也只在内容变化时更新。
- v1.5.1 修复画布复用时的坐标系缩放错误：复用同一 bitmap 时每帧重新创建 `NSGraphicsContext`，创建前临时把 `bitmap.size` 设为像素尺寸，绘制后改回点尺寸；否则 context 会把 2x 再叠一层，状态栏只显示左半边。
- CPU 折线按窗口峰值自适应；内存折线固定 0–100%，高度与文字一致。
- 所有组件关闭时，状态栏保留一个**静态三柱入口图标**，仍可点击打开面板/设置；此时不采样。

## 设置面板

![拖拽式设置面板](docs/settings-drag.png)

<sub>示例：4 个组件在显示区，2 个在备选区。截图包含「主面板排行」分区。</sub>

打开方式：

- 点击监控面板右下角的 **设置** 齿轮
- 右键状态栏图标 → **设置…**
- App 菜单 → **设置…**（⌘,）

设置项：

- **显示区 / 备选区**：组件拖拽排序、添加、移除
- **主面板排行**（仅直发版）：开关；展开行数 3 / 5 / 8 / 10，默认 5
- **数据刷新间隔**：1 秒 / 2 秒 / 5 秒
- **恢复默认**：6 个组件、1 秒刷新、排行开启 5 行
- 设置页顶部状态栏预览复用同一套可复用画布，不再每次都分配位图

## 主面板

![主面板](docs/preview-dark.png)

<sub>截图为经典自绘背景；macOS 26+ 使用系统 popover 材质。</sub>

- **CPU**：总占用、每核柱状、用户/系统、负载、最忙进程、60 点曲线
- **内存**：应用 / 联动 / 压缩 / 缓存四段堆叠条，swap，**压力百分比**（仅面板），最大内存进程
- **进程排行**：点击「最忙 / 最大」行展开；CPU、内存两张卡片各自独立；默认 5 行，可配置 3/5/8/10
- **应用图标**：直发版在展开行显示；只在当前展开中的行请求，后台串行队列解析，主线程只赋值
- **磁盘**：独立卡片，剩余容量 + 使用率
- **网络**：独立卡片，红色上行 / 青色下行读数，水平中轴对向柱图
- **背景**：macOS 26+ 使用系统 popover 材质；macOS 13–25 使用原来的自绘渐变
- 面板只在打开时刷新；关闭后不进行布局计算

### 网络柱图

- `NetworkBarsView` 固定 60 个槽位，柱数不随样本数量变化
- 以水平中轴为中心：上行红色向上、下行青色向下；上下行各自按窗口峰值缩放，避免较小方向只剩一条点线
- 数据不足时左侧补 0，空槽用中轴上的虚线刻度占位；刚打开面板、数据为空时仍显示完整的 60 个槽位
- 标题行使用红色 / 青色圆点和读数作为图例，直发版和 App Store 版共用

### 排行交互

- 数据门槛只看设置里的开关，不看展开状态：
  - 开关关：不扫描进程，摘要行与列表整体隐藏；副标题也不显示进程数
  - 开关开：每 2 秒扫描一次；摘要行需要 Top-1，因此扫描结果会立即显示
- 展开只决定显示几行；行数按 `limit` 池化（最多 10 个行视图），数据不足时多余行隐藏
- 高度重算只发生在结构变化：开关切换、数量变更、展开 / 收起；每个 tick 不再调用 `preferredSize`
- 例外：展开状态下可见行数真的变化（例如进程退出导致 Top-N 变短）时重算一次，避免内容被裁切
- `--render-preview --expanded` 仍然可用；离屏截图会等待图标回调，避免出现占位齿轮

## 进程排行实现

### 采样

`RankingOptions` 包含 `enabled` 和 `limit`；`SampleOptions.rankings` 把二者传给 `SystemSampler`。

1. 每 30 秒用 `proc_listallpids` 取一次整机进程总数（面板副标题显示用）；排行实际扫描用 `proc_listpids(PROC_UID_ONLY, getuid())` 取当前用户 PID（约 650 个），避免对 300 个必然失败的 root PID 调用 rusage。排行关闭时这些调用为 0。
2. 对用户 PID 列表按最多 8 个 worker 交错分片，`DispatchQueue.concurrentPerform` 并行调用 `proc_pid_rusage`。每个 worker 只写自己的 `ProcessScanPart`，并只保留本分片的 Top-N；主线程最后合并最多 `8 × N` 条候选，避免数据竞争和全量拷贝。
3. 从 rusage 取 `ri_user_time + ri_system_time` 计算 CPU 增量，取 `ri_phys_footprint` 作为内存；`previousProcessTimes` 保留下一次扫描的基线。
4. 分别按 CPU / 内存排序，截取 `limit` 行；**先截断再解析名字**。
5. 只为两个榜单最终展示的 PID 调用 `proc_pidpath`（首轮最多 `2 × N` 次），失败时回退 `proc_name`，再失败显示 `PID <n>`；名字缓存 120 秒，稳定后通常 0–2 次。
6. `cachedTopCPU` / `cachedTopMemory` 返回给 UI；扫描最多每 2 秒一次，即使刷新间隔设为 1 秒。

为什么并行：在冷唤醒或进程数接近 1000 时，全量串行 `proc_pid_rusage` 曾达到约 7 ms；按核心并行并过滤用户 PID 后，单轮 3 轮均值为 0.7–1.4 ms，满足 1.5 ms 的目标；冷唤醒首轮可能因线程池和系统负载出现更高抖动。

### 图标

- `AppIconCache` 只存在于直发版。
- 缓存键是 PID，缓存结果包括“没有图标”，避免每秒重复查询 LaunchServices。
- 后台串行队列调用 `NSRunningApplication(processIdentifier:).icon`；主线程只接收结果并赋值。
- 只有处于展开状态、且行可见的 PID 才请求图标；收起后不再发起新请求，在途结果会被忽略。
- 行 PID 变化时先恢复占位图标，避免显示上一个进程的图标。

### 高度与刷新

- `PanelViewController.preferredSize` 只在 `preparePanelForDisplay`、结构变化回调和离屏预览中调用。
- `apply` 每个 tick 只更新文字、图形和排行数据，不再读取 `preferredSize`。
- `NSTextField` 赋值统一走 `setText`，相同字符串不重复赋值，避免触发 Auto Layout / 重绘。
- 历史缓冲从 120 点降到 60 点；面板和状态栏都只保留最近 60 个采样。
- 磁盘容量 30 秒刷新一次；网络计数器按接口位置优先匹配，接口集合变化时回退名字匹配。

## 按需采样

| 不在显示区的组件 | 停止调用的 API |
| --- | --- |
| CPU 百分比 / 折线 / 每核柱全部拖走 | `host_processor_info`（不再读 tick） |
| 内存百分比 / 内存折线全部拖走 | `host_statistics64`、`vm.swapusage` |
| 网络拖走 | `getifaddrs`（不再遍历接口） |
| 显示区为空 + 面板关闭 | 定时器停止，完全不采样 |
| 面板打开时 | 不论显示区内容，CPU / 内存 / 磁盘 / 网络 / 负载全量采样 |
| 面板打开 + 排行关闭 | 不调用任何 libproc API，进程数为 0，副标题省略进程数 |
| 面板打开 + 排行开启 | 最多每 2 秒扫描一次；展开状态不改变扫描门槛 |

刷新间隔同时是 API 采样频率。面板打开时，进程级数据最多每 2 秒扫描一次；如果间隔设为 5 秒，则进程扫描也降到 5 秒。

## 指标口径

| 指标 | 口径 |
| --- | --- |
| CPU | `host_processor_info` 的 tick 增量；单核 0–100%，整机为所有核心聚合 |
| 内存“已用” | App 内存（internal − purgeable）+ 联动（wired）+ 压缩（compressor） |
| 内存压力 | `(wired + compressed + swapUsed) / 总内存`，0–100% |
| 内存构成 | 应用 / 联动 / 压缩 / 缓存四段；缓存可回收，单独显示 |
| Swap | `vm.swapusage` 的 `xsu_used / xsu_total` |
| 磁盘 | `statfs("/")` 的 `f_bavail` 与 `f_blocks`，十进制 GB，和 Finder 一致 |
| 网络 | `getifaddrs` 聚合所有 `IFF_UP` 且非 loopback 的 AF_LINK 接口，处理 32 位计数器回绕 |
| 负载 | `getloadavg`，仅面板展示 |
| 进程 CPU | `proc_pid_rusage` 的 user + system 时间差 / 采样间隔 |
| 进程内存 | `ri_phys_footprint`（物理内存足迹），仅面板展示 |

**关于内存压力与使用率**：状态栏的 `MEM 47%` 和面板大号的 `46%` 都是**已用内存占比**；面板底部额外显示 `压力 9%`。压力是一个可解释的近似值，不是 Apple 私有的 memorystatus 压力等级。

## 性能

### 验收结果

测试命令：

```bash
build/SysPeek.app/Contents/MacOS/SysPeek --benchmark
```

| 项目 | 结果 |
| --- | --- |
| 排行关 · 20 轮 libproc | `proc_listallpids=0`、`proc_pid_rusage=0`、`proc_pidpath=0` |
| 排行开 · 单轮扫描 | 0.7–1.4 ms（3 轮均值；冷唤醒首轮偶有抖动） |
| `proc_pidpath` / 轮 | 首轮 7–8 次；稳定后 0–2 次（120 秒名字缓存；上限 2 × N = 10） |
| 面板排行关 · 50 tick | `preferredSize` 调用 0 次 |
| 开关打开 / 数量 5→8 / 数量 8→5 / 展开 / 收起 / 开关关闭 | 各 1 次高度重算、1 次回调 |
| 首次展开主线程 | 约 0.3 ms（后台图标解析不计入） |
| 状态栏 · 50 帧（相同内容） | 位图分配 1 次；实际绘制 1 次；缓存命中 49 次 |
| 状态栏 · 50 帧（内容持续变化） | 位图分配仍为 1 次；绘制 50 次；之后新增 0 次 |

说明：`preferredSize` 单次约 0.3 ms；v1.5 把它从每个 tick 移到了结构变化时，因此面板打开、排行关闭时每 tick 的布局开销为 0。

### 常驻 CPU / RSS

测试方式：`ps -o cputime` 差分取平均；环境为 15 核 M5 Pro，1 秒刷新，默认 6 个状态栏组件。

| 场景 | CPU（单核百分比） | RSS |
| --- | --- | --- |
| 全部关闭 + 面板关闭 | **0.00%** | — |
| 默认组件 + 面板关闭 | **0.80%** | 91 MB |
| 面板打开 + 排行关闭 | **1.20%** | 117 MB |
| 面板打开 + 排行开启 | **1.15%** | 118 MB |
| App Store 版面板打开 | **1.00%** | 107 MB |

- 这里的 1% 是**一个核心的 1%**，在 15 核机器上约等于整机算力 0.07%。
- 全部关闭时 `Timer` 直接停掉、`SampleOptions` 为空，一条系统 API 都不调。
- 排行开启与关闭的常驻 CPU 差异很小：扫描每 2 秒一次，单轮约 1 ms；主要开销仍在状态栏绘制和面板定时刷新。
- App Store 版没有进程排行和图标，CPU 略低。

## 实现结构

```text
syspeek/
├── Sources/
│   ├── main.swift                    # 入口、自检、离屏预览、性能基准（#if DEBUG）
│   ├── AppDelegate.swift             # 状态栏、定时器、popover、菜单、按需采样、登录项
│   ├── SystemSampler.swift           # Mach / BSD / libproc 采集，并行进程扫描
│   ├── Model.swift                   # Snapshot、RankingOptions、SampleOptions、格式化
│   ├── StatusBarRenderer.swift       # 固定宽度状态栏图 + 可复用 Canvas
│   ├── PanelViewController.swift     # 主面板、拆卡、排行、网络柱图
│   ├── RankingListView.swift         # 可展开排行（#if !APP_STORE）
│   ├── AppIconCache.swift            # 进程图标缓存 / 后台预热（#if !APP_STORE）
│   ├── SettingsWindowController.swift# 设置窗口、排行分区、实时预览
│   ├── ComponentBoardView.swift      # 显示区 / 备选区拖放板
│   ├── Views.swift                   # 卡片、折线图、柱状图、堆叠条、网络柱图
│   ├── Appearance.swift              # 面板 26+ 系统材质 / 预览策略
│   └── Preferences.swift             # UserDefaults、RankingOptions、SMAppService 登录项
├── Resources/
│   ├── PrivacyInfo.xcprivacy         # 两版都打包
│   ├── SysPeek.entitlements          # App Store 版沙盒
│   └── AppIcon.icns
├── Info.plist                        # LSUIElement=true、版本 1.5.2、工具类 App
├── build.sh / build-appstore.sh / install.sh
└── docs/                             # 预览图
```

数据流：

```text
Timer (可配置 1/2/5s，tolerance 20%)
   │  根据 StatusComponents + 面板是否打开 + RankingOptions，计算 SampleOptions
   ▼
SystemSampler (串行后台队列)
   ├─ 只对 options 为 true 的指标调用系统 API
   ├─ 排行关闭：完全不调用 libproc
   ├─ 排行开启：最多 2s 一次，最多 8 路并行 rusage → 排序 → Top-N 取名
   └─ Snapshot
        │
        ▼
Main thread
   ├─ StatusBarRenderer：复用位图 + 内容指纹跳过
   ├─ PanelViewController：仅在 popover 打开时刷文字/图形，不重算高度
   └─ SettingsWindowController：仅在可见时刷新预览
```

## 方案权衡

这个需求有几个容易踩的坑：

| 方案 | 问题 |
| --- | --- |
| `NSStatusItem.button.title` 拼字符串 | 数字位数变化 → 宽度抖动；多组件排版不可控 |
| SwiftUI `MenuBarExtra` | 快速原型可以，但自绘多段曲线/柱状和固定宽度控制不如 AppKit 直接 |
| 每秒 `ps` / `top` / `vm_stat` | 子进程开销比自己读 Mach 计数器高一个数量级 |
| 每秒全量 `proc_pid_rusage` | 冷唤醒后接近 7 ms；v1.5 改为最多 8 路并行 + 2 秒节流 |
| 展开状态决定是否扫描 | 摘要行没有数据；v1.5 改为只看开关 |
| 每个 tick 都调 `preferredSize` | 上一版最大单项开销约 2.47 ms；v1.5 只在结构变化时调用 |
| 每次刷新都新建状态栏位图 | 分配 + 绘制开销；v1.5 复用画布并按内容指纹跳过 |
| 在状态栏文字里显示进程排行 | 信息过载；排行留在面板内，点击展开 |

当前选择：**AppKit 状态栏 + 自绘固定宽度图 + Mach/BSD 直接采样 + 并行 libproc Top-N + 结构驱动的面板布局**。

## 已知限制

1. **进程级权限**：`proc_pid_rusage` 只能读同用户、未被保护进程，`WindowServer` 等 root 进程会失败；整机 CPU/内存总量不受影响。要完整覆盖需要 privileged helper。
2. **App Store 版没有进程排行 / 图标**：App Sandbox 下不引入 libproc；相关代码在编译期剔除。CPU / 内存卡片到「负载 / 交换」行为止。
3. **内存压力是启发式**：`(wired + compressed + swap) / total` 接近 `memory_pressure` 的口径，但不是 Apple 私有 pressure level。
4. **折线自适应**：状态栏迷你曲线按窗口峰值缩放，用于观察波动；绝对值看文字。
5. **全开约 331 pt**：菜单栏拥挤或带刘海时，建议把“每核柱状图 / 内存折线图”拖到备选区。
6. **不含温度 / 风扇 / GPU / 电池**：需要 SMC / IOAccelerator / 专用传感器权限。
7. **ad-hoc 签名**：本机可直接运行；分发给别人需要 Developer ID + 公证。App Store 正式签名、provisioning profile 和 Transporter 上传不在脚本范围内。
8. **系统材质只在面板的 macOS 26+ 生效**：设置页与 13–25 的面板保持自绘外观；离屏预览默认平面，`--material` 只用于检查布局，PNG 不包含系统材质。
9. **图标缓存按 PID**：PID 被系统复用且新进程恰好有不同图标时，最坏情况会短暂显示旧图标；收起再展开或重启即可刷新。

## 命令行 / 调试

```bash
# 打印一次完整采样
build/SysPeek.app/Contents/MacOS/SysPeek --self-test

# 性能基准（排行关/开、状态栏画布、面板结构重算、首次展开耗时）
build/SysPeek.app/Contents/MacOS/SysPeek --benchmark

# 离屏渲染面板（不依赖屏幕录制权限）
build/SysPeek.app/Contents/MacOS/SysPeek --render-preview docs/raw/preview-dark.png --dark

# 展开排行后渲染
build/SysPeek.app/Contents/MacOS/SysPeek --render-preview docs/raw/preview-dark-expanded.png --dark --expanded

# 网络空数据状态（60 个空槽位）
build/SysPeek.app/Contents/MacOS/SysPeek --render-preview /tmp/network-empty.png --dark --empty-network

# 渲染设置页
build/SysPeek.app/Contents/MacOS/SysPeek --render-settings docs/raw/settings-dark.png --dark

# 渲染状态栏示意条
build/SysPeek.app/Contents/MacOS/SysPeek --render-status docs/raw/status.png
```

以上入口只存在于直发版（`-DDEBUG`）；App Store 版已在编译期剥离。

## Roadmap

- 温度 / 风扇（AppleSMC）
- GPU 占用（IOAccelerator）
- 进程列表页
- 多套状态栏布局预设
- 通用二进制与 Sparkle 更新
- Developer ID 签名 / 公证 / App Store 上架流程

## Changelog

版本变化见 [CHANGELOG.md](CHANGELOG.md)。

## License

MIT。图标由 `Resources/make_icon.py` 生成，可自行替换。
