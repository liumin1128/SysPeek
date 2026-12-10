# SysPeek 隐私政策 · Privacy Policy

最后更新：2026-12-10 · Last updated: 2026-12-10

## 简体中文

SysPeek 是一款运行在 macOS 菜单栏的系统监控工具。我们的隐私原则只有一句话：**你的数据留在你的 Mac 上。**

### 我们不收集任何数据

- 不收集个人身份信息（姓名、邮箱、电话号码、设备标识符等）。
- 不收集使用行为、崩溃日志或诊断数据。
- 不使用任何第三方分析、广告或跟踪 SDK。
- App 不包含账号系统，无需注册或登录。

### App 不发起网络请求

SysPeek 的所有统计（CPU、内存、磁盘、网络速率）都通过 macOS 提供的系统接口在本机读取并即时展示，不会发送到任何服务器。App 本身不包含任何联网代码。

### 登录时启动

如果你在设置中开启「登录时启动」，SysPeek 会使用 Apple 的 `SMAppService` 注册为登录项。该设置只保存在你的本机，可随时关闭。

### 数据存储

SysPeek 只在本机保存你的界面偏好（例如状态栏组件的顺序、刷新间隔）到 macOS 的用户偏好存储中。卸载 App 即随之移除。

### App Store 版本说明

App Store 版本运行在 App 沙盒中，仅使用系统公开接口读取整机 CPU、内存、磁盘与网络总量，不读取其他 App 的进程级信息。

### 联系我们

如有隐私相关疑问，请通过 [GitHub Issues](https://github.com/liumin1128/SysPeek/issues) 联系我们。

---

## English

SysPeek is a lightweight system monitor that lives in your macOS menu bar. Our privacy principle is simple: **your data stays on your Mac.**

### We collect nothing

- No personally identifiable information (name, email, phone number, device identifiers).
- No usage analytics, crash reports, or diagnostics.
- No third-party analytics, advertising, or tracking SDKs.
- No accounts, no sign-up, no login.

### The app makes no network requests

All metrics (CPU, memory, disk, network throughput) are read locally through macOS system interfaces and displayed immediately. Nothing is sent to any server. The app contains no networking code.

### Launch at login

If you enable "Launch at login", SysPeek registers itself as a login item via Apple's `SMAppService`. This preference is stored locally and can be turned off at any time.

### Local storage

SysPeek stores only your interface preferences (status bar component order, refresh interval) in macOS user defaults. Uninstalling the app removes them.

### App Store version

The App Store build runs in the App Sandbox and uses only public system APIs for machine-wide CPU, memory, disk, and network totals. It does not read per-process information of other apps.

### Contact

For privacy questions, please open an issue at [GitHub Issues](https://github.com/liumin1128/SysPeek/issues).
