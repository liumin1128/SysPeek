import AppKit

// MARK: - 命令行自检 / 离屏预览（不依赖屏幕录制权限）

private struct PreviewData {
    let snapshot: Snapshot
    let cpuHistory: [Double]
    let memoryHistory: [Double]
}

private enum PreviewError: Error {
    case bitmap
    case png
}

private func collectPreviewData() -> PreviewData {
    let sampler = SystemSampler()
    let all = SampleOptions(cpu: true, memory: true, disk: true, network: true, processes: true, load: true)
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
    to path: String,
    appearance: NSAppearance.Name?
) throws {
    let panel = PanelViewController()
    panel.update(with: data.snapshot, history: data.cpuHistory)
    if expanded {
        panel.setTopListsExpanded(cpu: true, memory: true)
    }
    let size = panel.preferredSize
    try render(view: panel.view, size: size, to: path, appearance: appearance)
    print("面板预览已写入  \(path)  (\(Int(size.width))×\(Int(size.height)) @2x)")
}

private func renderSettings(
    _ data: PreviewData,
    to path: String,
    appearance: NSAppearance.Name?,
    components: StatusComponents
) throws {
    let controller = SettingsViewController(components: components, interval: 1)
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

// MARK: - 入口

let arguments = CommandLine.arguments
let previewFlags = ["--self-test", "--render-preview", "--render-settings", "--render-status"]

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

Preferences.register()

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
