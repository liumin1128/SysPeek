<img src="docs/icon.png" width="92" align="right" alt="SysPeek 图标" />

# SysPeek

一个常驻 macOS 状态栏的轻量实时系统监控 App。纯原生 **Swift + AppKit**，无第三方依赖，构建产物约 **540 KB**。

![SysPeek 深色面板](docs/preview-dark.png)

## 先回答：可行性如何？

**完全可行，而且这是 macOS 上最合适的形态之一。** 关键能力都是系统自带的公开 API，不需要 root、辅助功能、屏幕录制或任何 TCC 权限：

| 需求 | 实现方式 | 可行性 |
| --- | --- | --- |
| 常驻状态栏 | `NSStatusItem` + 自定义 `NSImage` | 系统原生能力，稳定 |
| 点击弹出面板 | `NSPopover` | 系统原生能力，支持点外关闭 |
| CPU 总/分核 | `host_processor_info`（Mach） | 无权限要求 |
| 内存构成 / swap | `host_statistics64`、`sysctlbyname` | 无权限要求 |
| 磁盘容量 | `statfs("/")` | 无权限要求 |
| 网络上下行 | `getifaddrs` + `if_data` | 无权限要求 |
| 进程 CPU / 内存 | `libproc`（`proc_listallpids` / `proc_pid_rusage`） | 只能读同用户进程，见“已知限制” |
| 登录自启 | `~/Library/LaunchAgents` | 无需管理员权限；也可改用 `SMAppService` |
| 深色/浅色适配 | 语义色 + 模板/固定色绘制 | 系统自动处理 |

实测环境：**macOS 27.2.1 (26B131) / Apple M5 Pro / 48 GB**，编译目标 macOS 13+。

- 面板关闭：约 **1.0% CPU**、RSS 73 MB（物理 footprint 约 35 MB）
- 面板打开：约 **2.1% CPU**、RSS 107 MB
- 冷启动到状态栏出现：**< 1 秒**
- App 体积：**540 KB**，零依赖

真正的成本不在“能不能做”，而在细节打磨：状态栏宽度抖动、深浅色、每核曲线、进程权限、签名/公证、登录项路径。这个仓库把前几项都处理了。

## 功能

- **状态栏常驻**：CPU 迷你曲线 + 实时百分比，可选“迷你图表 / 百分比 / 仅图标”三种样式
- **CPU**：总占用、15 核逐核柱状图、用户/系统占比、1/5/15 分钟负载、最忙进程
- **内存**：应用 / 联动 / 压缩 / 缓存四段堆叠条，swap 使用量，最大内存进程
- **磁盘**：容量、剩余空间、使用率
- **网络**：实时下行 / 上行速度（聚合所有非 loopback 接口）
- **历史曲线**：保留最近 120 个采样点，面板显示最近 60 个点
- **刷新频率**：1 / 2 / 5 秒，面板底部直接切换
- **右键菜单**：显示模式、刷新频率、登录时自动启动、关于、退出
- **原生体验**：LSUIElement 无 Dock 图标、自动适配深浅色、无第三方框架

![SysPeek 浅色面板](docs/preview-light.png)

## 快速开始

要求：macOS 13+，已安装 Xcode Command Line Tools（`xcode-select --install`）。不需要完整 Xcode 工程。

```bash
cd syspeek
./build.sh
open build/SysPeek.app
```

首次启动会自动弹出一次面板。之后：

- **左键**状态栏图标：打开/关闭监控面板
- **右键**（或 Control + 左键）：打开设置菜单
- 面板底部可直接切换刷新频率和状态栏样式；面板右下角电源按钮退出

### 安装到 `~/Applications`

```bash
./install.sh
```

会把 App 拷贝到 `~/Applications/SysPeek.app` 并启动，不需要 sudo。

### 登录时自动启动

右键菜单 → **登录时自动启动**。勾选后会写入：

```text
~/Library/LaunchAgents/com.deepseek.syspeek.plist
```

下次登录生效。若 App 被移动，下一次启动会自动把登录项路径修正到当前位置。

### 命令行自检 / 生成预览图

```bash
# 打印一次完整采样数据，验证各指标是否正常
build/SysPeek.app/Contents/MacOS/SysPeek --self-test

# 离屏渲染面板（不依赖屏幕录制权限；历史曲线为演示数据，指标是真实采样）
build/SysPeek.app/Contents/MacOS/SysPeek --render-preview docs/preview-dark.png --dark
build/SysPeek.app/Contents/MacOS/SysPeek --render-preview docs/preview-light.png --light

# 启动时直接打开面板（调试用）
open build/SysPeek.app --args --show-panel
```

## 指标口径

| 指标 | 口径 |
| --- | --- |
| CPU | `host_processor_info` 的 tick 增量；单核 0–100%，整机为所有核心聚合；“用户/系统”为对应 tick 占比 |
| 内存“已用” | App 内存（internal − purgeable）+ 联动（wired）+ 压缩（compressor）；缓存单独展示为可回收部分 |
| 内存构成 | 应用 / 联动 / 压缩 / 缓存四段；空闲 = 总量 − 已用 − 缓存 |
| 交换 | `vm.swapusage` 的 `xsu_used / xsu_total` |
| 磁盘 | `statfs("/")` 的 `f_bavail`（普通用户可用）与 `f_blocks`，十进制 GB，和 Finder 口径一致 |
| 网络 | `getifaddrs` 聚合所有 `IFF_UP` 且非 loopback 接口，按接口做 32 位计数器回绕处理 |
| 进程 CPU | `proc_pid_rusage` 的 user + system 时间差 / 采样间隔；多线程进程可超过 100% |
| 进程内存 | `ri_phys_footprint`（物理内存足迹） |

内存的“已用”采用 Activity Monitor 风格的口径，可能与系统版本存在几 GB 级差异；缓存本身是可回收的，所以和“已用”分开显示。

## 实现架构

```text
Timer (1s, main run loop)
        │
        ▼
SystemSampler (串行后台队列)
  ├─ host_processor_info   → 每核 tick 增量
  ├─ host_statistics64     → 内存分页统计
  ├─ statfs / getifaddrs   → 磁盘、网络
  ├─ getloadavg            → 负载
  └─ libproc (仅面板打开时) → 进程 CPU / 内存 Top
        │  Snapshot
        ▼
Main thread
  ├─ NSStatusItem：重绘迷你曲线 + 标题
  └─ NSPopover / PanelViewController：刷新文字、柱状图、折线图
```

关键设计：

- **不 fork 子进程**：直接读 Mach / BSD 计数器，避免每秒 spawn `ps` / `vm_stat` / `top` 带来的额外开销。
- **采样与 UI 分离**：采样在串行后台队列，结果回主线程刷新 UI，避免卡顿。
- **按需扫描进程**：面板关闭时跳过 `proc_listallpids` / `proc_pid_rusage`（约 1000 个 PID 的扫描是主要开销），面板打开时每 2 秒扫描一次；空闲时 CPU 从约 2% 降到约 1%。
- **固定宽度百分比**：菜单栏用 `%3d%%` 补空格，避免 `9%` → `10%` 时状态栏宽度抖动。
- **离屏渲染自检**：`--render-preview` 不依赖屏幕录制权限，方便 CI/远程环境核验 UI。

### 代码结构

```text
syspeek/
├── Sources/
│   ├── main.swift                 # 入口、自检、离屏渲染
│   ├── AppDelegate.swift          # 状态栏、定时器、popover、右键菜单
│   ├── SystemSampler.swift        # Mach/libproc 指标采集
│   ├── Model.swift                # Snapshot 数据模型、单位格式化
│   ├── PanelViewController.swift  # 面板布局与数据绑定
│   ├── Views.swift                # 卡片、折线图、柱状图、堆叠条等自绘视图
│   └── Preferences.swift          # UserDefaults、LaunchAgent
├── Info.plist                     # LSUIElement=true，无 Dock 图标
├── Resources/                     # 图标与生成脚本
├── build.sh                       # swiftc 直接打包 .app
├── install.sh                     # 安装到 ~/Applications
└── docs/                          # 预览图
```

## 方案对比

| 方案 | 体积/内存 | 开发速度 | 状态栏定制 | 适用场景 |
| --- | --- | --- | --- | --- |
| **Swift + AppKit（本项目）** | 540 KB / 35 MB footprint | 中 | 完全可控（自绘曲线、任意布局） | 追求原生、轻量、长期常驻 |
| SwiftUI `MenuBarExtra` | ~1 MB / 类似 | 快 | 受 SwiftUI 限制，自绘状态栏图标略绕 | 快速做简单面板 |
| Electron / Tauri | 80–200 MB / 高 | 快 | 中 | 已有 Web 团队、跨平台 |
| Rust + gpui | 小 | 慢 | 中 | 愿意折腾新框架 |
| SwiftBar / xbar 插件 | 依赖宿主 | 很快 | 弱（文本/简单菜单） | 脚本党、一次性需求 |
| Stats / iStat Menus | 现成 | 无需开发 | 强 | 需要温度、风扇、GPU 等完整功能 |

这个需求的核心是“常驻 + 每秒刷新 + 极低开销”，AppKit 原生方案最匹配；SwiftUI 也能做，但自绘状态栏曲线和精确控制布局时反而更绕。

## 可行性风险与限制

1. **进程级数据有权限边界**：`proc_pid_rusage` / `proc_pidname` 只能读取同用户、未被保护的系统进程。本机 1003 个 PID 中约 680 个可读，`WindowServer` 等 root 进程读不到，所以“最忙进程/最大内存进程”只覆盖可读进程；**整机 CPU / 内存总量不受影响**。要完整覆盖需要 privileged helper 或 EndpointSecurity，得不偿失。
2. **未包含温度 / 风扇 / GPU / 电池**：这些需要 SMC（AppleSMC）或 IOAccelerator，属于另一套接口；当前版本刻意保持“简易”。
3. **签名与分发**：`build.sh` 使用 ad-hoc 签名，本机可直接运行；拷到另一台 Mac 会被 Gatekeeper 拦截，正式分发需要 Developer ID 签名 + 公证（notarization）。Mac App Store 的沙盒会限制 libproc，因此更适合站外分发。
4. **Swap 为 0**：这台 macOS 27 机器当前没有分配 swap，界面显示 `交换 0 B` 是正常现象。
5. **登录项是 LaunchAgent**：不是现代 `SMAppService`，但无需签名/权限，适合本地工具；若 App 被移动，下次启动会自动重写路径。
6. **状态栏空间**：默认宽度约 131 pt；菜单栏图标很多或带刘海时，可切到“仅图标”模式。

## Roadmap

- GPU 占用（IOAccelerator）
- 温度 / 风扇（AppleSMC）
- 电池健康与功耗
- 进程列表页（可排序、可搜索）
- 历史数据持久化与导出
- 通用二进制（arm64 + x86_64）与 Sparkle 自动更新
- Developer ID 签名 / 公证发布

## License

MIT。图标由仓库内 `Resources/make_icon.py` 生成，可自行替换。
