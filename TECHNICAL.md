<img src="docs/icon.png" width="92" align="right" alt="SysPeek 图标" />

# SysPeek 技术说明

本文保留完整的功能细节、指标口径、性能数据和实现说明。简洁版见 [README.md](README.md)。

当前版本 **1.4.13**：面板在 macOS 26+ 使用系统 popover 材质，设置页与 macOS 13–25 保持原来的自绘外观；状态栏组件仍为「显示区 / 备选区」拖拽管理。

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
| 登录自启 | `~/Library/LaunchAgents` | 无需管理员权限 |

实测环境：**macOS 27.2.1 (26B131) / Apple M5 Pro / 48 GB**，编译目标 macOS 13+。

- App 体积 **约 708 KB**，零第三方依赖
- 全部组件关闭、面板关闭：**约 0.10% CPU**（定时器直接停止）
- 全部组件开启、面板关闭：**约 1.18% CPU**、RSS 77 MB
- 全部组件开启、面板打开：**约 1.38% CPU**、RSS 102 MB
- 冷启动到状态栏出现：**< 1 秒**

v1.4 把状态栏字号、曲线高度、核心柱和组件间距整体放大了一档，优先保证菜单栏里能看清。v1.4.1 把状态栏 MEM 统一为内存使用率，并让内存折线使用固定 0–100% 比例，避免低压力值被自适应放大。v1.4.2 把网络速率的小字加大加粗到 9 pt bold；v1.4.3 把整条状态栏图高度从 22 pt 提高到 24 pt，接近菜单栏高度。v1.4.4 收紧左右留白；v1.4.5 把网络改回左对齐、组件宽度压缩到 50 pt；v1.4.6 撤掉自绘三角箭头，恢复字体箭头并加大到 10 pt bold。

v1.4.12 起面板背景交给 `NSPopover` 的系统材质；设置页在 v1.4.12 曾尝试 `NSVisualEffectView`，但浅色桌面下背景发灰、文字对比度不足，v1.4.13 已回滚为原来的自绘渐变。没有引入 `NSGlassEffectView`，因此最低系统仍是 macOS 13，布局、交互、采样和签名策略都不变。

真正的难点不在“能不能读数据”，而在状态栏布局：系统会给文字标题按内容宽度排版，数字位数一变就会抖。这个版本改成**整条状态栏先画成一张固定尺寸的图**，数值只改变图里的内容，不改变图片宽度，所以不会跳。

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

- 状态栏图高度 **24 pt**，左右留白 4 pt；全部开启约 **331 pt**，菜单栏空间不够时把不需要的组件拖到备选区即可。
- 整条状态栏是一张 **2x 模板图**，深浅色菜单栏自动反色，不会出现白底白字。
- CPU 折线按窗口峰值自适应，低负载时也能看出波动；内存折线固定 0–100%，高度与文字一致。
- 所有组件都关闭时，状态栏保留一个**静态三柱入口图标**，仍可点击打开面板/设置；此时不采样。

## 设置面板

![拖拽式设置面板](docs/settings-drag.png)

<sub>示例：4 个组件在显示区，2 个在备选区。拖动对象就是按真实状态栏样式绘制的组件卡片，不是通用按钮；卡片使用静态示例数据，顶部预览使用实时数据。截图为经典自绘背景；设置页在所有系统上保持一致。</sub>

打开方式：

- 点击监控面板右下角的 **设置** 齿轮
- 右键状态栏图标 → **设置…**
- App 菜单 → **设置…**（⌘,）

设置项：

- **显示区**：当前出现在状态栏的组件，数组顺序就是状态栏从左到右的顺序
- **备选区**：未显示的组件；拖到显示区即可添加
- **拖动排序**：组件卡片本身就是拖拽对象，在显示区内自由拖动，松手立即生效
- **拖下来移除**：把显示区组件卡片拖到下方备选区即可移除
- **静态卡片**：卡片用固定的 CPU / 内存 / 网络示例数据绘制；顶部预览是实时的
- **实时预览**：设置页顶部按当前顺序渲染状态栏，显示 `N / 6 项`
- **数据刷新间隔**：1 秒 / 2 秒 / 5 秒
- **恢复默认**：6 个组件按默认顺序全部显示 + 1 秒刷新

拖放顺序会立即持久化到 `status.order`，重启后保持不变；旧版布尔开关会自动迁移。

设置页在所有系统上保持原来的自绘渐变；v1.4.13 撤回了 26+ 的 `NSVisualEffectView` 背景，因为浅色桌面下背景发灰、文字对比度不足。窗口标题栏、尺寸、拖拽和所有控件行为不变。

### 按需采样

这是“不显示就不采样”的具体规则：

| 不在显示区的组件 | 停止调用的 API |
| --- | --- |
| CPU 百分比 / 折线 / 每核柱全部拖走 | `host_processor_info`（不再读 tick） |
| 内存百分比 / 内存折线全部拖走 | `host_statistics64`、`vm.swapusage` |
| 网络拖走 | `getifaddrs`（不再遍历接口） |
| 显示区为空 + 面板关闭 | 定时器停止，完全不采样 |
| 面板打开时 | 不论显示区内容，CPU / 内存 / 磁盘 / 网络 / 负载 / 进程全量采样 |

刷新间隔同时是 API 采样频率。面板打开时，进程级数据最多每 2 秒扫描一次；如果间隔设为 5 秒，则进程扫描也降到 5 秒。

## 主面板

![主面板](docs/preview-dark.png)

<sub>截图为经典自绘背景；macOS 26+ 使用系统 popover 材质。</sub>

- **CPU**：总占用、每核柱状、用户/系统、负载、最忙进程、60 点曲线
- **内存**：应用 / 联动 / 压缩 / 缓存四段堆叠条，swap，**压力百分比**（仅面板），最大内存进程（可展开前 5）
- **磁盘 / 网络**：剩余容量、使用率、实时上下行
- **背景**：macOS 26+ 使用系统 popover 材质；macOS 13–25 使用原来的自绘渐变
- 面板只在打开时刷新；关闭后不进行布局计算

浅色模式：

![浅色主面板](docs/preview-light.png)

## 指标口径

| 指标 | 口径 |
| --- | --- |
| CPU | `host_processor_info` 的 tick 增量；单核 0–100%，整机为所有核心聚合 |
| 内存“已用” | App 内存（internal − purgeable）+ 联动（wired）+ 压缩（compressor） |
| 内存压力 | `(wired + compressed + swapUsed) / 总内存`，0–100% |
| 内存构成 | 应用 / 联动 / 压缩 / 缓存四段；缓存可回收，单独显示 |
| Swap | `vm.swapusage` 的 `xsu_used / xsu_total` |
| 磁盘 | `statfs("/")` 的 `f_bavail` 与 `f_blocks`，十进制 GB，和 Finder 一致 |
| 网络 | `getifaddrs` 聚合所有 `IFF_UP` 且非 loopback 接口，处理 32 位计数器回绕 |
| 负载 | `getloadavg`，仅面板展示 |
| 进程 CPU | `proc_pid_rusage` 的 user + system 时间差 / 采样间隔 |
| 进程内存 | `ri_phys_footprint`（物理内存足迹），仅面板展示 |

**关于内存压力与使用率**：状态栏的 `MEM 47%` 和面板大号的 `46%` 都是**已用内存占比**；面板底部额外显示 `压力 9%`。

内存压力是一个可解释的近似值，不是 Apple 私有的 memorystatus 压力等级：

```text
pressure = (wired + compressed + swapUsed) / totalMemory
```

在本机 `memory_pressure -Q` 显示“90% free”（约 10% 压力）时，面板底部压力约 9%，口径接近。压力不再占用状态栏文字，避免和已用内存混淆。

## 快速开始

要求：macOS 13+，已安装 Xcode Command Line Tools（`xcode-select --install`）。

```bash
cd syspeek
./build.sh
open build/SysPeek.app
```

安装到当前用户目录：

```bash
./install.sh        # 拷贝到 ~/Applications/SysPeek.app 并启动
```

首次启动会自动弹出一次监控面板。之后：

- **左键**状态栏图标：打开/关闭监控面板
- **右键**（或 Control + 左键）：打开菜单（设置、登录自启、关于、退出）
- 面板右下角 **齿轮**：设置；**电源**：退出

### 命令行自检 / 预览

```bash
# 打印一次完整采样
build/SysPeek.app/Contents/MacOS/SysPeek --self-test

# 离屏渲染面板（不依赖屏幕录制权限）
build/SysPeek.app/Contents/MacOS/SysPeek --render-preview docs/raw/preview-dark.png --dark

# 渲染设置页
build/SysPeek.app/Contents/MacOS/SysPeek --render-settings docs/raw/settings-dark.png --dark

# 渲染状态栏示意条
build/SysPeek.app/Contents/MacOS/SysPeek --render-status docs/raw/status.png

# 按当前保存的组件顺序渲染示意条（调试）
build/SysPeek.app/Contents/MacOS/SysPeek --render-status docs/raw/status-current.png --current

# 检查 macOS 26+ 的透明布局（离屏图不包含系统材质）
build/SysPeek.app/Contents/MacOS/SysPeek --render-preview /tmp/panel.png --dark --material
```

离屏渲染没有窗口背景，系统 popover 材质不会出现在 PNG 里。因此预览默认使用旧的平面外观，`--material` 只用于检查面板在 26+ 透明背景下的布局。

## 性能

测试方式：`ps -o cputime` 差分取平均；环境为 15 核 M5 Pro，1 秒刷新。

| 场景 | CPU（单核百分比） | RSS | 采样 |
| --- | --- | --- | --- |
| 全部关闭 + 面板关闭 | **0.10%** | — | 定时器停止，无 API 调用 |
| 全部开启 + 面板关闭 | **1.18%** | 77 MB | 按组件采样 |
| 全部开启 + 面板打开 | **1.38%** | 102 MB | 全量采样 |

- 这里的 1% 是**一个核心的 1%**，在 15 核机器上约等于整机算力 0.07%。
- 全部关闭时不是“采样了但不画”，而是 `Timer` 直接停掉、`SampleOptions` 为空，一条系统 API 都不调。
- 面板打开时多出的开销主要来自每 2 秒遍历约 1000 个 PID；状态栏自身绘制占比很小。
- 切到 5 秒刷新，采样与重绘频率同步下降。

## 实现结构

```text
syspeek/
├── Sources/
│   ├── main.swift                    # 入口、自检、离屏预览
│   ├── AppDelegate.swift             # 状态栏、定时器、popover、菜单、按需采样编排
│   ├── SystemSampler.swift           # Mach / BSD / libproc 指标采集
│   ├── Model.swift                   # Snapshot、SampleOptions、StatusComponents、格式化
│   ├── StatusBarRenderer.swift       # 固定宽度状态栏图渲染（模板图）
│   ├── PanelViewController.swift     # 主面板布局与数据绑定
│   ├── SettingsWindowController.swift# 设置窗口、实时预览
│   ├── ComponentBoardView.swift      # 显示区 / 备选区拖放板
│   ├── Views.swift                   # 卡片、折线图、柱状图、堆叠条等
│   ├── Appearance.swift              # 面板 26+ 系统材质 / 预览策略
│   └── Preferences.swift             # UserDefaults、LaunchAgent
├── Info.plist                        # LSUIElement=true
├── Resources/                        # 图标与生成脚本
├── build.sh / install.sh
└── docs/                             # 预览图
```

数据流：

```text
Timer (可配置 1/2/5s)
   │  根据 StatusComponents + 面板是否打开，计算 SampleOptions
   ▼
SystemSampler (串行后台队列)
   ├─ 只对 options 为 true 的指标调用系统 API
   ├─ 进程扫描只在面板打开时进行，且最多 2s 一次
   └─ Snapshot
        │
        ▼
Main thread
   ├─ StatusBarRenderer：固定尺寸模板图
   ├─ PanelViewController：仅在 popover 打开时刷新
   └─ SettingsWindowController：仅在可见时刷新预览
```

## 方案权衡

这个需求有几个容易踩的坑：

| 方案 | 问题 |
| --- | --- |
| `NSStatusItem.button.title` 拼字符串 | 数字位数变化 → 宽度抖动；多组件排版不可控 |
| SwiftUI `MenuBarExtra` | 快速原型可以，但自绘多段曲线/柱状和固定宽度控制不如 AppKit 直接 |
| 每秒 `ps` / `top` / `vm_stat` | 子进程开销比自己读 Mach 计数器高一个数量级 |
| 引入第三方系统监控库 | 体积、依赖和 API 封装成本，底层仍是同一批接口 |
| 全部关闭还保留定时器 | 看似空闲，实际每秒仍唤醒、采样、重绘 |

当前选择：**AppKit 状态栏 + 自绘固定宽度图 + Mach/BSD 直接采样 + 按组件裁剪采样范围**。

## 已知限制

1. **进程级权限**：`proc_pid_rusage` 只能读同用户、未被保护进程，`WindowServer` 等 root 进程会失败；整机 CPU/内存总量不受影响。要完整覆盖需要 privileged helper。
2. **内存压力是启发式**：`(wired + compressed + swap) / total` 接近 `memory_pressure` 的口径，但不是 Apple 私有 pressure level。
3. **折线自适应**：状态栏迷你曲线按窗口峰值缩放，用于观察波动；绝对值看文字。
4. **全开约 331 pt**：菜单栏拥挤或带刘海时，建议把“每核柱状图 / 内存折线图”拖到备选区。
5. **不含温度 / 风扇 / GPU / 电池**：需要 SMC / IOAccelerator，属于另一套接口。
6. **ad-hoc 签名**：本机可直接运行；分发给别人需要 Developer ID + 公证，Mac App Store 沙盒也会限制 libproc。
7. **系统材质只在面板的 macOS 26+ 生效**：设置页与 13–25 的面板保持自绘外观；离屏预览默认平面，`--material` 只用于检查布局，PNG 不包含系统材质。

## Roadmap

- 温度 / 风扇（AppleSMC）
- GPU 占用（IOAccelerator）
- 进程列表页
- 多套状态栏布局预设
- 通用二进制与 Sparkle 更新
- Developer ID 签名 / 公证

## Changelog

版本变化见 [CHANGELOG.md](CHANGELOG.md)。

## License

MIT。图标由 `Resources/make_icon.py` 生成，可自行替换。
