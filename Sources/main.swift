import AppKit

// MARK: - 命令行自检 / 离屏预览（不依赖屏幕录制权限）

private func runSelfTest(renderPath: String?, appearance: NSAppearance.Name?) -> Never {
    _ = NSApplication.shared

    let sampler = SystemSampler()
    _ = sampler.sample()
    Thread.sleep(forTimeInterval: 1.1)
    _ = sampler.sample()
    Thread.sleep(forTimeInterval: 1.1)
    let snapshot = sampler.sample()

    print("CPU       \(Fmt.percent(snapshot.cpu))  (用户 \(Fmt.percent(snapshot.cpuUser)) / 系统 \(Fmt.percent(snapshot.cpuSystem)))  \(snapshot.coreCount) 核")
    print("每核      " + snapshot.perCore.map { String(format: "%.0f%%", $0 * 100) }.joined(separator: " "))
    print("内存      \(Fmt.bytes(snapshot.memory.used)) / \(Fmt.bytes(snapshot.memory.total))  \(Fmt.percent(snapshot.memory.usage))")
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

    if let renderPath {
        let panel = PanelViewController()
        panel.update(with: snapshot, history: demoHistory(endingAt: snapshot.cpu))
        do {
            try render(panel: panel, to: renderPath, appearance: appearance)
            print("预览已写入  \(renderPath)  (\(Int(panel.preferredSize.width))×\(Int(panel.preferredSize.height)) @2x)")
        } catch {
            print("预览写入失败: \(error)")
            exit(1)
        }
    }
    exit(0)
}

private func demoHistory(endingAt value: Double) -> [Double] {
    var samples: [Double] = []
    let base = max(0.04, value)
    for index in 0..<60 {
        let t = Double(index) / 59.0
        let wave = sin(t * Double.pi * 3.2) * 0.10 + sin(t * Double.pi * 7.4) * 0.045
        let jitter = Double((index * 17) % 7) * 0.006
        samples.append(min(0.94, max(0.02, base + wave + jitter)))
    }
    samples[samples.count - 1] = min(0.94, max(0.02, value))
    return samples
}

private enum PreviewError: Error {
    case bitmap
    case png
}

private func render(panel: PanelViewController, to path: String, appearance: NSAppearance.Name?) throws {
    let size = panel.preferredSize
    panel.view.frame = NSRect(origin: .zero, size: size)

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
    window.contentView = panel.view
    window.setContentSize(size)

    panel.view.frame = NSRect(origin: .zero, size: size)
    panel.view.layoutSubtreeIfNeeded()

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
    panel.view.cacheDisplay(in: panel.view.bounds, to: bitmap)

    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw PreviewError.png
    }
    try data.write(to: URL(fileURLWithPath: path))
}

// MARK: - 入口

let arguments = CommandLine.arguments

if arguments.contains("--self-test") || arguments.contains("--render-preview") {
    var renderPath: String?
    if let index = arguments.firstIndex(of: "--render-preview"), index + 1 < arguments.count {
        renderPath = arguments[index + 1]
    }
    var appearance: NSAppearance.Name?
    if arguments.contains("--light") { appearance = .aqua }
    if arguments.contains("--dark") { appearance = .darkAqua }
    runSelfTest(renderPath: renderPath, appearance: appearance)
}

Preferences.register()

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
