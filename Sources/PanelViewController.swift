import AppKit

/// 菜单栏弹出的监控面板。
final class PanelViewController: NSViewController {

    var onIntervalChange: ((Double) -> Void)?
    var onDisplayModeChange: ((DisplayMode) -> Void)?
    var onQuit: (() -> Void)?

    private let width: CGFloat = 344

    private let subtitleLabel = makeLabel("正在采样…", size: 10, color: .tertiaryLabelColor)

    private let cpuValueLabel = makeLabel("—", size: 22, weight: .semibold, color: .labelColor, mono: true)
    private let cpuCoreLabel = makeLabel("—", size: 10, color: .tertiaryLabelColor, mono: true)
    private let cpuSpark = SparklineView()
    private let coreBars = CoreBarsView()
    private let loadLabel = makeLabel("负载 —", size: 10, color: .secondaryLabelColor, mono: true)
    private let splitLabel = makeLabel("用户 — · 系统 —", size: 10, color: .tertiaryLabelColor, mono: true)
    private let topCPULabel = makeLabel("最忙 —", size: 10, color: .secondaryLabelColor)

    private let memValueLabel = makeLabel("—", size: 22, weight: .semibold, color: .labelColor, mono: true)
    private let memDetailLabel = makeLabel("— / —", size: 10, color: .tertiaryLabelColor, mono: true)
    private let memBar = StackedBarView()
    private let appLegend = makeLabel("—", size: 10, weight: .medium, color: .labelColor, mono: true)
    private let wiredLegend = makeLabel("—", size: 10, weight: .medium, color: .labelColor, mono: true)
    private let compressedLegend = makeLabel("—", size: 10, weight: .medium, color: .labelColor, mono: true)
    private let cachedLegend = makeLabel("—", size: 10, weight: .medium, color: .labelColor, mono: true)
    private let swapLabel = makeLabel("交换 —", size: 10, color: .tertiaryLabelColor, mono: true)
    private let topMemoryLabel = makeLabel("最大 —", size: 10, color: .secondaryLabelColor)

    private let diskValueLabel = makeLabel("—", size: 10.5, color: .secondaryLabelColor, mono: true)
    private let diskMeter = MeterView()
    private let downLabel = makeLabel("↓ —", size: 10.5, color: Palette.down, mono: true)
    private let upLabel = makeLabel("↑ —", size: 10.5, color: Palette.up, mono: true)

    private let intervalButton = NSPopUpButton()
    private let modeButton = NSPopUpButton()

    private var rootStack: NSStackView!

    // MARK: - 生命周期

    override func loadView() {
        let root = PanelBackgroundView(frame: NSRect(x: 0, y: 0, width: width, height: 470))
        root.translatesAutoresizingMaskIntoConstraints = false
        root.widthAnchor.constraint(equalToConstant: width).isActive = true

        let header = makeHeader()
        let cpuCard = makeCard(makeCPUContent())
        let memoryCard = makeCard(makeMemoryContent())
        let diskCard = makeCard(makeDiskNetworkContent())
        let footer = makeFooter()

        rootStack = vStack([header, cpuCard, memoryCard, diskCard, footer], spacing: 10, alignment: .leading)
        root.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            rootStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            rootStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
        ])
        // 显式拉齐每个卡片/行的宽度，避免 NSStackView 按内容宽度收缩 CPU 卡片
        for item in rootStack.arrangedSubviews {
            item.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        }

        view = root
    }

    /// 面板最终尺寸（用于 popover 与离屏预览）
    var preferredSize: NSSize {
        view.layoutSubtreeIfNeeded()
        let height = max(300, rootStack.fittingSize.height + 28)
        return NSSize(width: width, height: ceil(height))
    }

    // MARK: - 构建 UI

    private func makeHeader() -> NSView {
        let badge = BadgeView(symbol: "gauge.with.dots.needle.67percent")
        let title = makeLabel("SysPeek", size: 13.5, weight: .semibold, color: .labelColor)
        let textStack = vStack([title, subtitleLabel], spacing: 1, alignment: .leading)

        let liveDot = DotView(size: 5, color: .systemGreen)
        let liveLabel = makeLabel("实时", size: 10, color: .secondaryLabelColor)

        let header = hStack([badge, textStack, flexibleSpacer(), liveDot, liveLabel], spacing: 8)
        header.heightAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
        return header
    }

    private func makeCPUContent() -> NSView {
        let title = makeLabel("CPU", size: 13, weight: .semibold, color: .labelColor)
        let titleRow = hStack([title, flexibleSpacer(), cpuValueLabel, cpuCoreLabel], spacing: 7)

        cpuSpark.heightAnchor.constraint(equalToConstant: 44).isActive = true
        coreBars.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let loadRow = hStack([loadLabel, flexibleSpacer(), splitLabel], spacing: 6)

        let flame = makeSymbol("flame.fill", size: 9, color: .systemOrange)
        let topRow = hStack([flame, topCPULabel], spacing: 4)

        return vStack([titleRow, cpuSpark, coreBars, loadRow, topRow], spacing: 7)
    }

    private func makeMemoryContent() -> NSView {
        let title = makeLabel("内存", size: 13, weight: .semibold, color: .labelColor)
        let titleRow = hStack([title, flexibleSpacer(), memValueLabel, memDetailLabel], spacing: 8)

        memBar.heightAnchor.constraint(equalToConstant: 10).isActive = true

        let grid = NSGridView(views: [
            [legendItem(color: Palette.memory, title: "应用", value: appLegend),
             legendItem(color: Palette.wired, title: "联动", value: wiredLegend)],
            [legendItem(color: Palette.compressed, title: "压缩", value: compressedLegend),
             legendItem(color: Palette.cached.withAlphaComponent(0.55), title: "缓存", value: cachedLegend)],
        ])
        grid.rowSpacing = 5
        grid.columnSpacing = 16
        grid.xPlacement = .leading
        grid.yPlacement = .center
        grid.translatesAutoresizingMaskIntoConstraints = false

        swapLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        topMemoryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let footerRow = hStack([swapLabel, flexibleSpacer(), topMemoryLabel], spacing: 6)

        return vStack([titleRow, memBar, grid, footerRow], spacing: 8)
    }

    private func legendItem(color: NSColor, title: String, value: NSTextField) -> NSView {
        let dot = DotView(size: 6, color: color)
        let label = makeLabel(title, size: 10, color: .secondaryLabelColor)
        return hStack([dot, label, value], spacing: 4)
    }

    private func makeDiskNetworkContent() -> NSView {
        let diskTitle = makeLabel("磁盘", size: 11, weight: .medium, color: .labelColor)
        let diskRow = hStack([
            makeSymbol("internaldrive.fill", size: 10, color: Palette.disk),
            diskTitle,
            flexibleSpacer(),
            diskValueLabel,
        ], spacing: 6)
        diskMeter.heightAnchor.constraint(equalToConstant: 8).isActive = true

        let netTitle = makeLabel("网络", size: 11, weight: .medium, color: .labelColor)
        let netRow = hStack([
            makeSymbol("network", size: 10, color: .secondaryLabelColor),
            netTitle,
            flexibleSpacer(),
            downLabel,
            upLabel,
        ], spacing: 8)

        return vStack([diskRow, diskMeter, netRow], spacing: 8)
    }

    private func makeFooter() -> NSView {
        let refreshTitle = makeLabel("刷新", size: 10, color: .tertiaryLabelColor)

        intervalButton.addItems(withTitles: ["1 秒", "2 秒", "5 秒"])
        intervalButton.item(at: 0)?.tag = 1
        intervalButton.item(at: 1)?.tag = 2
        intervalButton.item(at: 2)?.tag = 5
        intervalButton.selectItem(withTag: 1)
        intervalButton.controlSize = .small
        intervalButton.font = .systemFont(ofSize: 10)
        intervalButton.bezelStyle = .rounded
        intervalButton.target = self
        intervalButton.action = #selector(intervalChanged(_:))
        intervalButton.toolTip = "状态栏刷新频率"

        let modeTitle = makeLabel("显示", size: 10, color: .tertiaryLabelColor)
        modeButton.addItems(withTitles: DisplayMode.allCases.map(\.title))
        for (index, mode) in DisplayMode.allCases.enumerated() {
            modeButton.item(at: index)?.tag = index
            modeButton.item(at: index)?.representedObject = mode.rawValue
        }
        modeButton.selectItem(withTag: 0)
        modeButton.controlSize = .small
        modeButton.font = .systemFont(ofSize: 10)
        modeButton.bezelStyle = .rounded
        modeButton.target = self
        modeButton.action = #selector(modeChanged(_:))
        modeButton.toolTip = "菜单栏显示方式"

        let quitButton = NSButton()
        quitButton.translatesAutoresizingMaskIntoConstraints = false
        quitButton.isBordered = false
        quitButton.image = NSImage(
            systemSymbolName: "power",
            accessibilityDescription: "退出"
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        quitButton.contentTintColor = .tertiaryLabelColor
        quitButton.target = self
        quitButton.action = #selector(quitTapped)
        quitButton.toolTip = "退出 SysPeek"
        quitButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        quitButton.heightAnchor.constraint(equalToConstant: 20).isActive = true

        let version = makeLabel("v1.0", size: 9, color: .tertiaryLabelColor, mono: true)

        let footer = hStack([
            refreshTitle, intervalButton,
            makeLabel("·", size: 10, color: .tertiaryLabelColor),
            modeTitle, modeButton,
            flexibleSpacer(),
            version, quitButton,
        ], spacing: 5)
        return footer
    }

    private func makeCard(_ content: NSView) -> CardView {
        let card = CardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])
        return card
    }

    // MARK: - 数据刷新

    func update(with snapshot: Snapshot, history: [Double]) {
        subtitleLabel.stringValue = "已运行 \(Fmt.uptime(snapshot.uptime)) · \(snapshot.processCount) 个进程"

        let cpu = snapshot.cpu
        cpuValueLabel.stringValue = Fmt.percent(cpu)
        cpuValueLabel.textColor = cpu >= 0.9 ? .systemRed : (cpu >= 0.75 ? .systemOrange : .labelColor)
        cpuCoreLabel.stringValue = "\(snapshot.coreCount) 核"
        cpuSpark.values = history
        coreBars.values = snapshot.perCore
        loadLabel.stringValue = "负载 \(Fmt.load(snapshot.load))"
        splitLabel.stringValue = "用户 \(Fmt.percent(snapshot.cpuUser)) · 系统 \(Fmt.percent(snapshot.cpuSystem))"

        if let top = snapshot.topCPU.first {
            let value = top.cpu >= 10
                ? String(format: "%.0f%%", top.cpu)
                : String(format: "%.1f%%", top.cpu)
            topCPULabel.stringValue = "最忙 \(displayName(top.name)) · \(value)"
        } else {
            topCPULabel.stringValue = "最忙 —"
        }

        let memory = snapshot.memory
        memValueLabel.stringValue = Fmt.percent(memory.usage)
        memValueLabel.textColor = memory.usage >= 0.9 ? .systemRed : (memory.usage >= 0.8 ? .systemOrange : .labelColor)
        memDetailLabel.stringValue = "\(Fmt.bytes(memory.used)) / \(Fmt.bytes(memory.total))"

        let free = max(0, Double(memory.total) - Double(memory.used) - Double(memory.cached))
        memBar.segments = [
            .init(value: Double(memory.app), color: Palette.memory),
            .init(value: Double(memory.wired), color: Palette.wired),
            .init(value: Double(memory.compressed), color: Palette.compressed),
            .init(value: Double(memory.cached), color: Palette.cached.withAlphaComponent(0.5)),
            .init(value: free, color: .clear),
        ]

        appLegend.stringValue = Fmt.bytes(memory.app)
        wiredLegend.stringValue = Fmt.bytes(memory.wired)
        compressedLegend.stringValue = Fmt.bytes(memory.compressed)
        cachedLegend.stringValue = Fmt.bytes(memory.cached)
        swapLabel.stringValue = "交换 \(Fmt.bytes(memory.swapUsed))"
        if let top = snapshot.topMemory.first {
            topMemoryLabel.stringValue = "最大 \(displayName(top.name)) · \(Fmt.bytes(top.memory))"
        } else {
            topMemoryLabel.stringValue = "最大 —"
        }

        diskValueLabel.stringValue = "剩余 \(Fmt.diskBytes(snapshot.disk.free)) · \(Fmt.percent(snapshot.disk.usage)) 已用"
        diskMeter.value = snapshot.disk.usage
        downLabel.stringValue = "↓ \(Fmt.rate(snapshot.network.down))"
        upLabel.stringValue = "↑ \(Fmt.rate(snapshot.network.up))"
    }

    private func displayName(_ name: String) -> String {
        var value = name
        if let helperRange = value.range(of: " Helper") {
            let prefix = String(value[..<helperRange.lowerBound])
            if !prefix.isEmpty { value = prefix }
        }
        if value.count > 24 {
            value = String(value.prefix(23)) + "…"
        }
        return value
    }

    // MARK: - 控件同步

    func selectInterval(_ seconds: Double) {
        intervalButton.selectItem(withTag: Int(seconds.rounded()))
    }

    func selectDisplayMode(_ mode: DisplayMode) {
        if let index = DisplayMode.allCases.firstIndex(of: mode) {
            modeButton.selectItem(at: index)
        }
    }

    // MARK: - 交互

    @objc private func intervalChanged(_ sender: NSPopUpButton) {
        let tag = sender.selectedItem?.tag ?? 1
        onIntervalChange?(Double(tag))
    }

    @objc private func modeChanged(_ sender: NSPopUpButton) {
        let index = max(0, sender.indexOfSelectedItem)
        let modes = DisplayMode.allCases
        guard index < modes.count else { return }
        onDisplayModeChange?(modes[index])
    }

    @objc private func quitTapped() {
        onQuit?()
    }
}
