import AppKit

/// 菜单栏弹出的监控面板。
final class PanelViewController: NSViewController {

    var onOpenSettings: (() -> Void)?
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

    private var cpuTopChevron: NSImageView!
    private var memTopChevron: NSImageView!
    private var cpuTopList: NSStackView!
    private var memTopList: NSStackView!
    private var cpuTopRows: [TopProcessRow] = []
    private var memTopRows: [TopProcessRow] = []
    private var cpuTopExpanded = false
    private var memTopExpanded = false
    var onPreferredSizeChange: ((NSSize) -> Void)?

    private let diskValueLabel = makeLabel("—", size: 10.5, color: .secondaryLabelColor, mono: true)
    private let diskMeter = MeterView()
    private let downLabel = makeLabel("↓ —", size: 10.5, color: Palette.down, mono: true)
    private let upLabel = makeLabel("↑ —", size: 10.5, color: Palette.up, mono: true)

    private let refreshLabel = makeLabel("每 1 秒刷新", size: 10, color: .tertiaryLabelColor, mono: true)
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
        let icon = makeSymbol("cpu", size: 10, color: Palette.cpu)
        let title = makeLabel("CPU", size: 13, weight: .semibold, color: .labelColor)
        let titleRow = hStack([icon, title, cpuCoreLabel, flexibleSpacer(), cpuValueLabel], spacing: 6)

        cpuSpark.heightAnchor.constraint(equalToConstant: 44).isActive = true
        coreBars.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let loadRow = hStack([loadLabel, flexibleSpacer(), splitLabel], spacing: 6)

        let flame = makeSymbol("flame.fill", size: 9, color: .systemOrange)
        cpuTopChevron = makeSymbol("chevron.right", size: 8, color: .tertiaryLabelColor, weight: .semibold)
        let topRow = hStack([flame, topCPULabel, flexibleSpacer(), cpuTopChevron], spacing: 4)
        let topClickable = makeClickableRow(
            topRow,
            action: #selector(toggleCPUTop),
            toolTip: "点击查看 CPU 前 5"
        )

        let list = makeTopProcessList(isMemory: false)
        cpuTopList = list.stack
        cpuTopRows = list.rows

        let content = vStack([titleRow, cpuSpark, coreBars, loadRow, topClickable, cpuTopList], spacing: 7)
        topClickable.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        cpuTopList.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return content
    }

    private func makeMemoryContent() -> NSView {
        let icon = makeSymbol("memorychip", size: 10, color: Palette.wired)
        let title = makeLabel("内存", size: 13, weight: .semibold, color: .labelColor)
        let titleRow = hStack([icon, title, memDetailLabel, flexibleSpacer(), memValueLabel], spacing: 6)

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

        let swapRow = hStack([swapLabel, flexibleSpacer()], spacing: 6)

        memTopChevron = makeSymbol("chevron.right", size: 8, color: .tertiaryLabelColor, weight: .semibold)
        let memTopIcon = makeSymbol("chart.bar.fill", size: 9, color: Palette.wired)
        let topRow = hStack([memTopIcon, topMemoryLabel, flexibleSpacer(), memTopChevron], spacing: 4)
        let topClickable = makeClickableRow(
            topRow,
            action: #selector(toggleMemoryTop),
            toolTip: "点击查看内存前 5"
        )

        let list = makeTopProcessList(isMemory: true)
        memTopList = list.stack
        memTopRows = list.rows

        let content = vStack([titleRow, memBar, grid, swapRow, topClickable, memTopList], spacing: 8)
        topClickable.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        memTopList.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        return content
    }

    private func makeClickableRow(_ content: NSView, action: Selector, toolTip: String) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)

        let button = NSButton()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.isTransparent = true
        button.title = ""
        button.focusRingType = .none
        button.target = self
        button.action = action
        button.toolTip = toolTip
        container.addSubview(button)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            button.topAnchor.constraint(equalTo: container.topAnchor),
            button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    private func makeTopProcessList(isMemory: Bool) -> (stack: NSStackView, rows: [TopProcessRow]) {
        var rows: [TopProcessRow] = []
        var views: [NSView] = []

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        views.append(divider)

        for _ in 0..<5 {
            let rank = makeLabel("", size: 9.5, color: .tertiaryLabelColor, mono: true)
            rank.widthAnchor.constraint(equalToConstant: 14).isActive = true

            let name = makeLabel("—", size: 10, color: .secondaryLabelColor)
            let value = makeLabel("—", size: 10, color: .secondaryLabelColor, mono: true)
            value.alignment = .right
            value.widthAnchor.constraint(equalToConstant: isMemory ? 50 : 44).isActive = true

            let row = hStack([rank, name, flexibleSpacer(), value], spacing: 6)
            row.isHidden = true
            rows.append(TopProcessRow(root: row, rank: rank, name: name, value: value))
            views.append(row)
        }

        let stack = vStack(views, spacing: 3)
        stack.isHidden = true
        return (stack, rows)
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
        let settingsButton = NSButton(title: "设置", target: self, action: #selector(settingsTapped))
        settingsButton.isBordered = false
        settingsButton.font = .systemFont(ofSize: 10.5, weight: .medium)
        settingsButton.contentTintColor = .secondaryLabelColor
        settingsButton.image = NSImage(
            systemSymbolName: "gearshape",
            accessibilityDescription: "设置"
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
        settingsButton.imagePosition = .imageLeading
        settingsButton.imageHugsTitle = true
        settingsButton.toolTip = "状态栏组件与刷新设置"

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

        return hStack([refreshLabel, flexibleSpacer(), settingsButton, quitButton], spacing: 8)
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
        _ = view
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
        updateTopRows(cpuTopRows, processes: snapshot.topCPU) { process in
            process.cpu >= 10
                ? String(format: "%.0f%%", process.cpu)
                : String(format: "%.1f%%", process.cpu)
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
        swapLabel.stringValue = "交换 \(Fmt.bytes(memory.swapUsed)) · 压力 \(Fmt.percent(memory.pressure))"
        if let top = snapshot.topMemory.first {
            topMemoryLabel.stringValue = "最大 \(displayName(top.name)) · \(Fmt.bytes(top.memory))"
        } else {
            topMemoryLabel.stringValue = "最大 —"
        }
        updateTopRows(memTopRows, processes: snapshot.topMemory) { process in
            Fmt.bytes(process.memory)
        }

        diskValueLabel.stringValue = "剩余 \(Fmt.diskBytes(snapshot.disk.free)) · \(Fmt.percent(snapshot.disk.usage)) 已用"
        diskMeter.value = snapshot.disk.usage
        downLabel.stringValue = "↓ \(Fmt.rate(snapshot.network.down))"
        upLabel.stringValue = "↑ \(Fmt.rate(snapshot.network.up))"
    }

    private func updateTopRows(
        _ rows: [TopProcessRow],
        processes: [ProcessStat],
        value: (ProcessStat) -> String
    ) {
        for (index, row) in rows.enumerated() {
            guard index < processes.count else {
                row.root.isHidden = true
                continue
            }
            let process = processes[index]
            row.root.isHidden = false
            row.rank.stringValue = "\(index + 1)"
            row.name.stringValue = displayName(process.name)
            row.name.toolTip = process.name
            row.value.stringValue = value(process)
        }
    }

    private func updateChevron(_ imageView: NSImageView, expanded: Bool) {
        let name = expanded ? "chevron.down" : "chevron.right"
        imageView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
    }

    @objc private func toggleCPUTop() {
        cpuTopExpanded.toggle()
        applyTopExpansion()
    }

    @objc private func toggleMemoryTop() {
        memTopExpanded.toggle()
        applyTopExpansion()
    }

    func setTopListsExpanded(cpu: Bool, memory: Bool) {
        _ = view
        cpuTopExpanded = cpu
        memTopExpanded = memory
        applyTopExpansion(notify: false)
    }

    private func applyTopExpansion(notify: Bool = true) {
        cpuTopList.isHidden = !cpuTopExpanded
        memTopList.isHidden = !memTopExpanded
        updateChevron(cpuTopChevron, expanded: cpuTopExpanded)
        updateChevron(memTopChevron, expanded: memTopExpanded)
        guard notify else { return }
        view.layoutSubtreeIfNeeded()
        onPreferredSizeChange?(preferredSize)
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

    func setRefreshLabel(_ seconds: Double) {
        refreshLabel.stringValue = "每 \(Int(seconds)) 秒刷新"
    }

    // MARK: - 交互

    @objc private func settingsTapped() {
        onOpenSettings?()
    }

    @objc private func quitTapped() {
        onQuit?()
    }
}


private struct TopProcessRow {
    let root: NSView
    let rank: NSTextField
    let name: NSTextField
    let value: NSTextField
}
