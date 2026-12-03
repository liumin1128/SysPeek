<img src="docs/icon.png" width="88" align="right" alt="SysPeek 图标" />

# SysPeek

**轻量级 macOS 菜单栏系统监控。** 纯原生 **Swift + AppKit**，零第三方依赖；macOS 26+ 面板使用系统材质。

`macOS 13+` · `Apple Silicon` · `Swift 5` · `708 KB` · `MIT`

[下载最新版](https://github.com/liumin1128/SysPeek/releases/latest) · [技术说明](TECHNICAL.md) · [变更记录](CHANGELOG.md)

## 状态栏

<img src="docs/status-preview.png" width="720" alt="SysPeek 状态栏示意" />

菜单栏组件可自由拖拽、排序和移除；未启用的组件不会采样。

- CPU 百分比 / 折线 / 每核柱状
- 内存使用率 / 折线
- 网络上行 / 下行
- 固定宽度模板图，数值变化不会导致状态栏跳动

## 主面板

<img src="docs/preview-expanded-dark.png" width="440" alt="SysPeek 主面板" />

<sub>截图为经典自绘背景；macOS 26+ 的面板背景由系统 popover 材质提供。</sub>

CPU、内存构成与压力、磁盘、网络和实时曲线。点击 CPU 的「最忙」或内存的「最大」行，可展开前 5 排行。

在 macOS 26 及以上，面板背景交给系统 popover 材质（Liquid Glass 风格）；macOS 13–25 以及设置页保持原来的自绘背景。

## 功能

- **CPU**：总占用、逐核柱状、用户/系统占比、负载、最忙进程
- **内存**：应用 / 联动 / 压缩 / 缓存堆叠条，swap，内存压力，最大内存进程
- **磁盘 / 网络**：剩余容量、使用率、实时上下行
- **状态栏**：组件自由组合、拖拽排序、固定宽度、1/2/5 秒刷新
- **Top 5**：点击 CPU / 内存的最大占用行，展开前 5 进程排行
- **按需采样**：只对显示中的组件调用系统 API；全部关闭时定时器停止
- **原生体验**：macOS 26+ 面板系统材质、深色/浅色自适应、无 Dock 图标、登录自启、零第三方依赖

## 安装

### 下载

1. 打开 [最新 Release](https://github.com/liumin1128/SysPeek/releases/latest)，下载 `SysPeek-1.4.13-macOS-arm64.zip`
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

## 性能

在 Apple M5 Pro / macOS 27 上实测，1 秒刷新：

| 场景 | CPU（单核） | RSS |
| --- | --- | --- |
| 全部组件关闭、面板关闭 | 0.10% | — |
| 全部组件开启、面板关闭 | 约 1.2% | 77 MB |
| 全部组件开启、面板打开 | 约 1.4% | 102 MB |

App 体积 **708 KB**。更完整的指标口径、采样策略和性能说明见 [技术说明](TECHNICAL.md)。

## 已知限制

- 进程级统计只能读取同用户进程，`WindowServer` 等 root 进程不可见；整机 CPU / 内存总量不受影响
- 暂不包含温度、风扇、GPU、电池
- ad-hoc 签名、未公证；分发给其他 Mac 需右键打开或自行签名
- 当前 Release 为 arm64，未提供 Intel / 通用二进制

## License

MIT
