import AppKit

#if DEBUG
// MARK: - 命令行自检 / 离屏预览（不依赖屏幕录制权限）
// 仅 DEBUG 构建包含这些入口；App Store 版会在编译期整体剔除。

private struct PreviewData {
    let snapshot: Snapshot
    let cpuHistory: [Double]
    let memoryHistory: [Double]
}

private enum PreviewError: Error {
    case bitmap
    case png
}

private func allSampleOptions() -> SampleOptions {
    var options = SampleOptions()
    options.cpu = true
    options.memory = true
    options.disk = true
    options.network = true
    options.load = true
    options.rankings = .standard
    return options
}

private func collectPreviewData() -> PreviewData {
    let sampler = SystemSampler()
    let all = allSampleOptions()
    _ = sampler.sample(options: all)
    Thread.sleep(forTimeInterval: 1.1)
    _ = sampler.sample(options: all)
    Thread.sleep(forTimeInterval: 1.1)
    let snapshot = sampler.sample(options: all)

    return PreviewData(
        snapshot: snapshot,
        cpuHistory: demoHistory(endingAt: snapshot.cpu, relativeAmplitude: 0.65),
        memoryHistory: demoHistory(endingAt: snapshot.memory.usage, relativeAmplitude: 0.08)
    )
}

private func demoHistory(endingAt value: Double, relativeAmplitude: Double) -> [Double] {
    let base = max(0.01, value)
    let amplitude = max(base * relativeAmplitude, 0.002)
    var samples: [Double] = []
    for index in 0..<60 {
        let t = Double(index) / 59.0
        let wave = sin(t * Double.pi * 3.2) * 0.7 + sin(t * Double.pi * 7.7) * 0.3
        let jitter = Double((index * 13) % 7) / 7.0 - 0.5
        let sample = base + amplitude * (wave + jitter * 0.35)
        samples.append(min(0.98, max(0.002, sample)))
    }
    samples[samples.count - 1] = min(0.98, max(0.002, value))
    return samples
}

private func printMetrics(_ snapshot: Snapshot) {
    print("CPU       \(Fmt.percent(snapshot.cpu))  (用户 \(Fmt.percent(snapshot.cpuUser)) / 系统 \(Fmt.percent(snapshot.cpuSystem)))  \(snapshot.coreCount) 核")
    print("每核      " + snapshot.perCore.map { String(format: "%.0f%%", $0 * 100) }.joined(separator: " "))
    print("内存      \(Fmt.bytes(snapshot.memory.used)) / \(Fmt.bytes(snapshot.memory.total))  \(Fmt.percent(snapshot.memory.usage))  压力 \(Fmt.percent(snapshot.memory.pressure))")
    print("  应用    \(Fmt.bytes(snapshot.memory.app))")
    print("  联动    \(Fmt.bytes(snapshot.memory.wired))")
    print("  压缩    \(Fmt.bytes(snapshot.memory.compressed))")
    print("  缓存    \(Fmt.bytes(snapshot.memory.cached))")
    print("  交换    \(Fmt.bytes(snapshot.memory.swapUsed)) / \(Fmt.bytes(snapshot.memory.swapTotal))")
    print("磁盘      剩余 \(Fmt.diskBytes(snapshot.disk.free)) / \(Fmt.diskBytes(snapshot.disk.total))  \(Fmt.percent(snapshot.disk.usage)) 已用")
    print("网络      ↓ \(Fmt.rate(snapshot.network.down))  ↑ \(Fmt.rate(snapshot.network.up))")
    print("负载      \(Fmt.load(snapshot.load))   进程 \(snapshot.processCount)")
    print("最忙 CPU  " + snapshot.topCPU.prefix(3).map { "\($0.name) \(String(format: "%.1f%%", $0.cpu))" }.joined(separator: ", "))
    print("最大内存  " + snapshot.topMemory.prefix(3).map { "\($0.name) \(Fmt.bytes($0.memory))" }.joined(separator: ", "))
    print("运行时间  \(Fmt.uptime(snapshot.uptime))")
}

private func render(view: NSView, size: NSSize, to path: String, appearance: NSAppearance.Name?) throws {
    view.frame = NSRect(origin: .zero, size: size)

    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    if let appearance {
        window.appearance = NSAppearance(named: appearance)
    }
    window.contentView = view
    window.setContentSize(size)

    view.frame = NSRect(origin: .zero, size: size)
    view.layoutSubtreeIfNeeded()

    let scale: CGFloat = 2
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width * scale),
        pixelsHigh: Int(size.height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw PreviewError.bitmap
    }

    bitmap.size = size
    view.cacheDisplay(in: view.bounds, to: bitmap)

    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw PreviewError.png
    }
    try data.write(to: URL(fileURLWithPath: path))
}

private func renderPanel(
    _ data: PreviewData,
    expanded: Bool,
    emptyNetwork: Bool,
    to path: String,
    appearance: NSAppearance.Name?
) throws {
    let panel = PanelViewController()
#if !APP_STORE
    panel.applyRankingOptions(.standard, notify: false)
#endif
    if emptyNetwork {
        var sample = data.snapshot
        sample.network = NetworkStats()
        panel.update(with: sample, history: data.cpuHistory)
    } else {
        seedNetworkHistory(panel, snapshot: data.snapshot)
        panel.update(with: data.snapshot, history: data.cpuHistory)
    }
#if !APP_STORE
    if expanded {
        panel.setRankingsExpanded(cpu: true, memory: true)
        AppIconCache.shared.flushForPreview()
    }
#endif
    let size = panel.preferredSize
    try render(view: panel.view, size: size, to: path, appearance: appearance)
    print("面板预览已写入  \(path)  (\(Int(size.width))×\(Int(size.height)) @2x)")
}

/// 离屏截图里给网络柱图补一点历史，避免只有一根柱。
private func seedNetworkHistory(_ panel: PanelViewController, snapshot: Snapshot) {
    let baseDown = max(snapshot.network.down, 12_000)
    let baseUp = max(snapshot.network.up, 3_000)
    for offset in stride(from: NetworkBarsView.barCount - 1, through: 1, by: -1) {
        var sample = snapshot
        sample.date = snapshot.date.addingTimeInterval(Double(-offset))
        let wave = 0.55 + 0.45 * sin(Double(offset) * 0.8)
        sample.network = NetworkStats(
            down: baseDown * wave,
            up: baseUp * (0.45 + 0.55 * cos(Double(offset) * 0.65))
        )
        panel.update(with: sample, history: [])
    }
}

private func renderSettings(
    _ data: PreviewData,
    to path: String,
    appearance: NSAppearance.Name?,
    components: StatusComponents
) throws {
    let controller = SettingsViewController(
        components: components,
        interval: 1,
        rankings: .standard
    )
    controller.updateData(
        snapshot: data.snapshot,
        cpuHistory: data.cpuHistory,
        memoryHistory: data.memoryHistory
    )
    _ = controller.view
    controller.refreshPreview()
    let size = controller.preferredSize
    try render(view: controller.view, size: size, to: path, appearance: appearance)
    print("设置页预览已写入  \(path)  (\(Int(size.width))×\(Int(size.height)) @2x)")
}

private func renderStatusStrip(
    _ data: PreviewData,
    components: StatusComponents,
    to path: String
) throws {
    let status = StatusBarRenderer.image(
        components: components,
        snapshot: data.snapshot,
        cpuHistory: data.cpuHistory,
        memoryHistory: data.memoryHistory,
        ink: .white,
        template: false
    )
    let width = max(320, status.size.width + 60)
    let height: CGFloat = 40
    let scale: CGFloat = 2

    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(width * scale),
        pixelsHigh: Int(height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw PreviewError.bitmap
    }

    bitmap.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: scale, y: scale)

    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)
    NSColor(srgbRed: 0.10, green: 0.10, blue: 0.115, alpha: 1).setFill()
    background.fill()
    if let gradient = NSGradient(colors: [
        NSColor.white.withAlphaComponent(0.06),
        NSColor.white.withAlphaComponent(0.0),
    ]) {
        gradient.draw(in: background, angle: -90)
    }
    NSColor.white.withAlphaComponent(0.08).setStroke()
    background.lineWidth = 1
    background.stroke()

    status.draw(in: NSRect(
        x: 30,
        y: (height - status.size.height) / 2,
        width: status.size.width,
        height: status.size.height
    ))

    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw PreviewError.png
    }
    try png.write(to: URL(fileURLWithPath: path))
    print("状态栏预览已写入  \(path)  (\(Int(width))×\(Int(height)) @2x)")
}

// MARK: - 性能基准

#if !APP_STORE
private func benchmarkSnapshot() -> Snapshot {
    var snapshot = Snapshot()
    snapshot.cpu = 0.42
    snapshot.cpuUser = 0.3
    snapshot.cpuSystem = 0.12
    snapshot.perCore = (0..<15).map { Double($0 % 7) / 10 }
    snapshot.coreCount = snapshot.perCore.count
    snapshot.load = [2.1, 1.9, 1.7]
    snapshot.memory = MemoryStats(total: 48 * 1_073_741_824)
    snapshot.memory.app = 20 * 1_073_741_824
    snapshot.memory.wired = 3 * 1_073_741_824
    snapshot.memory.compressed = 1 * 1_073_741_824
    snapshot.memory.cached = 10 * 1_073_741_824
    snapshot.disk = DiskStats(total: 494_000_000_000, free: 383_000_000_000)
    snapshot.network = NetworkStats(down: 120_000, up: 24_000)
    snapshot.uptime = 82_000
    snapshot.processCount = 900
    snapshot.topCPU = (0..<10).map {
        ProcessStat(pid: pid_t(10_000 + $0), name: "Process \($0)", cpu: 8 - Double($0) * 0.5, memory: 100_000_000)
    }
    snapshot.topMemory = (0..<10).map {
        ProcessStat(pid: pid_t(20_000 + $0), name: "Memory \($0)", cpu: 0.5, memory: UInt64(900_000_000 - $0 * 50_000_000))
    }
    return snapshot
}

private func runBenchmark() {
    _ = NSApplication.shared
    AppearancePolicy.forceLegacySurface = true
    print("== SysPeek 性能基准 ==")

    // 1. 排行关闭：libproc 调用必须为 0。
    let offSampler = SystemSampler()
    var offOptions = allSampleOptions()
    offOptions.rankings = .disabled
    for _ in 0..<20 {
        _ = offSampler.sample(options: offOptions)
    }
    let offDiagnostics = offSampler.diagnostics
    print("排行关 · 20 轮: proc_listallpids=\(offDiagnostics.processListCalls) proc_pid_rusage=\(offDiagnostics.rusageCalls) proc_pidpath=\(offDiagnostics.pathCalls)")

    // 2. 排行开启：进程扫描耗时与每轮取名次数。
    let scanSampler = SystemSampler()
    var onOptions = allSampleOptions()
    onOptions.rankings = .standard
    _ = scanSampler.sample(options: onOptions)
    var scanDurations: [Double] = []
    for _ in 0..<3 {
        Thread.sleep(forTimeInterval: 2.1)
        _ = scanSampler.sample(options: onOptions)
        scanDurations.append(scanSampler.diagnostics.lastProcessScanDuration)
    }
    let diagnostics = scanSampler.diagnostics
    let average = scanDurations.reduce(0, +) / Double(scanDurations.count)
    print("  三轮: " + scanDurations.map { String(format: "%.3f", $0) }.joined(separator: " / ") + " ms")
    print(String(
        format: "排行开 · 扫描 %.3f ms/轮（3 轮均值），上次 %.3f ms；proc_pid_rusage %d 次，proc_pidpath %d 次",
        average,
        diagnostics.lastProcessScanDuration,
        diagnostics.lastScanRusageCalls,
        diagnostics.lastScanPathCalls
    ))
    print(String(
        format: "  拆分: 列 PID %.3f ms，并行 rusage %.3f ms，排序+取名 %.3f ms",
        diagnostics.lastScanListDuration,
        diagnostics.lastScanRusageDuration,
        diagnostics.lastScanRankDuration
    ))

    // 3. 状态栏画布：同帧复用位图。
    let snapshot = benchmarkSnapshot()
    let canvas = StatusBarRenderer.Canvas()
    let signature = StatusBarRenderer.signature(
        components: .standard,
        snapshot: snapshot,
        cpuHistory: [0.2, 0.3, 0.42],
        memoryHistory: [0.5, 0.51, 0.52]
    )
    for _ in 0..<50 {
        _ = canvas.render(
            components: .standard,
            snapshot: snapshot,
            cpuHistory: [0.2, 0.3, 0.42],
            memoryHistory: [0.5, 0.51, 0.52],
            signature: signature
        )
    }
    print("状态栏 · 50 帧: 首次分配 \(canvas.bitmapAllocationCount) 次，之后新增 \(max(0, canvas.bitmapAllocationCount - 1)) 次，实际绘制 \(canvas.drawCount) 次，缓存命中 \(canvas.cachedFrameCount) 次")

    // 内容持续变化时仍应复用同一块位图（只新增 context 与绘制）。
    let changingCanvas = StatusBarRenderer.Canvas()
    let changingComponents = StatusComponents(order: [.cpuCores, .network, .cpuSparkline])
    for index in 0..<50 {
        let history = Array(repeating: 0.2, count: 30) + [Double(index) / 100]
        let sig = StatusBarRenderer.signature(
            components: changingComponents,
            snapshot: snapshot,
            cpuHistory: history,
            memoryHistory: [0.5]
        )
        _ = changingCanvas.render(
            components: changingComponents,
            snapshot: snapshot,
            cpuHistory: history,
            memoryHistory: [0.5],
            signature: sig
        )
    }
    print("状态栏 · 50 帧内容变化: 首次分配 \(changingCanvas.bitmapAllocationCount) 次，之后新增 \(max(0, changingCanvas.bitmapAllocationCount - 1)) 次，实际绘制 \(changingCanvas.drawCount) 次")

    // 4. 面板 tick 不重算高度；结构事件各只重算一次。
    let panel = PanelViewController()
    panel.onPreferredSizeChange = { _ in }
    panel.applyRankingOptions(.disabled, notify: false)
    _ = panel.view
    panel.update(with: snapshot, history: [0.2, 0.3, 0.42])
    let tickBaseline = panel.preferredSizeComputationCount
    for _ in 0..<50 {
        panel.update(with: snapshot, history: [0.2, 0.3, 0.42])
    }
    let tickDelta = panel.preferredSizeComputationCount - tickBaseline
    print("面板 · 排行关 50 tick: preferredSize 调用 \(tickDelta) 次")

    var heightCallbacks = 0
    panel.onPreferredSizeChange = { _ in heightCallbacks += 1 }
    func measure(_ name: String, _ action: () -> Void) {
        let before = panel.preferredSizeComputationCount
        let callbacksBefore = heightCallbacks
        action()
        let delta = panel.preferredSizeComputationCount - before
        print("面板 · \(name): 高度重算 \(delta) 次，回调 \(heightCallbacks - callbacksBefore) 次")
    }
    measure("开关打开") { panel.applyRankingOptions(.standard) }
    measure("数量 5 → 8") { panel.applyRankingOptions(RankingOptions(enabled: true, limit: 8)) }
    measure("数量 8 → 5") { panel.applyRankingOptions(.standard) }
    panel.update(with: snapshot, history: [])
    measure("CPU 展开") { panel.setRankingsExpanded(cpu: true, memory: false) }
    measure("CPU 收起") { panel.setRankingsExpanded(cpu: false, memory: false) }
    measure("开关关闭") { panel.applyRankingOptions(.disabled) }

    // 5. 首次展开的主线程耗时（不含后台图标解析）。
    let expandPanel = PanelViewController()
    expandPanel.applyRankingOptions(.standard, notify: false)
    _ = expandPanel.view
    expandPanel.update(with: snapshot, history: [])
    let started = DispatchTime.now().uptimeNanoseconds
    expandPanel.setRankingsExpanded(cpu: true, memory: true)
    let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
    print(String(format: "面板 · 首次展开主线程 %.2f ms（%.2f ms 内完成算通过）", elapsedMs, 10.0))
}
#endif

// MARK: - 入口

let arguments = CommandLine.arguments
let previewFlags = ["--self-test", "--render-preview", "--render-settings", "--render-status"]

#if !APP_STORE
if arguments.contains("--benchmark") {
    runBenchmark()
    exit(0)
}
#endif

if previewFlags.contains(where: { arguments.contains($0) }) {
    _ = NSApplication.shared
    // 离屏渲染没有窗口背景，系统材质无法正确出图；预览默认走旧的平面外观。
    // 需要检查 macOS 26+ 的布局时传 --material（此时背景是透明的）。
    AppearancePolicy.forceLegacySurface = !arguments.contains("--material")
    let data = collectPreviewData()
    printMetrics(data.snapshot)

    do {
        if let index = arguments.firstIndex(of: "--render-preview"), index + 1 < arguments.count {
            var appearance: NSAppearance.Name?
            if arguments.contains("--light") { appearance = .aqua }
            if arguments.contains("--dark") { appearance = .darkAqua }
            try renderPanel(
                data,
                expanded: arguments.contains("--expanded"),
                emptyNetwork: arguments.contains("--empty-network"),
                to: arguments[index + 1],
                appearance: appearance
            )
        }
        if let index = arguments.firstIndex(of: "--render-settings"), index + 1 < arguments.count {
            var appearance: NSAppearance.Name?
            if arguments.contains("--light") { appearance = .aqua }
            if arguments.contains("--dark") { appearance = .darkAqua }
            let components = arguments.contains("--mixed")
                ? StatusComponents(order: [.cpuText, .cpuSparkline, .memoryText, .network])
                : .standard
            try renderSettings(data, to: arguments[index + 1], appearance: appearance, components: components)
        }
        if let index = arguments.firstIndex(of: "--render-status"), index + 1 < arguments.count {
            let statusComponents = arguments.contains("--current")
                ? Preferences.statusComponents
                : StatusComponents.standard
            try renderStatusStrip(data, components: statusComponents, to: arguments[index + 1])
        }
    } catch {
        print("预览写入失败: \(error)")
        exit(1)
    }
    exit(0)
}
#endif

Preferences.register()

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
