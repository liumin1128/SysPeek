import AppKit

/// 菜单栏弹出的监控面板。
final class PanelViewController: NSViewController {

    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?
    var onPreferredSizeChange: ((NSSize) -> Void)?

    private let width: CGFloat = 344

    private let subtitleLabel = makeLabel("正在采样…", size: 10, color: .tertiaryLabelColor)

    private let cpuValueLabel = makeLabel("—", size: 22, weight: .semibold, color: .labelColor, mono: true)
    private let cpuCoreLabel = makeLabel("—", size: 10, color: .tertiaryLabelColor, mono: true)
    private let cpuSpark = SparklineView()
    private let coreBars = CoreBarsView()
    private let loadLabel = makeLabel("负载 —", size: 10, color: .secondaryLabelColor, mono: true)
    private let splitLabel = makeLabel("用户 — · 系统 —", size: 10, color: .tertiaryLabelColor, mono: true)

    private let memValueLabel = makeLabel("—", size: 22, weight: .semibold, color: .labelColor, mono: true)
    private let memDetailLabel = makeLabel("— / —", size: 10, color: .tertiaryLabelColor, mono: true)
    private let memBar = StackedBarView()
    private let appLegend = makeLabel("—", size: 10, weight: .medium, color: .labelColor, mono: true)
    private let wiredLegend = makeLabel("—", size: 10, weight: .medium, color: .labelColor, mono: true)
    private let compressedLegend = makeLabel("—", size: 10, weight: .medium, color: .labelColor, mono: true)
    private let cachedLegend = makeLabel("—", size: 10, weight: .medium, color: .labelColor, mono: true)
    private let swapLabel = makeLabel("交换 —", size: 10, color: .tertiaryLabelColor, mono: true)

    private let diskValueLabel = makeLabel("—", size: 10.5, color: .secondaryLabelColor, mono: true)
    private let diskMeter = MeterView()

    private let upLabel = makeLabel("↑ —", size: 10.5, color: Palette.networkUp, mono: true)
    private let downLabel = makeLabel("↓ —", size: 10.5, color: Palette.networkDown, mono: true)
    private let networkBars = NetworkBarsView()

    private let refreshLabel = makeLabel("每 1 秒刷新", size: 10, color: .tertiaryLabelColor, mono: true)
    private var rootStack: NSStackView!

    private var networkDownHistory: [Double] = []
    private var networkUpHistory: [Double] = []
    private var lastNetworkSampleDate = Date.distantPast

#if !APP_STORE
    private let cpuRanking = RankingListView(metric: .cpu)
    private let memRanking = RankingListView(metric: .memory)
    private var rankingOptions = RankingOptions.standard
#endif

#if DEBUG
    private(set) var preferredSizeComputationCount = 0
#endif

    // MARK: - 生命周期

    override func loadView() {
        let root = PanelBackgroundView(frame: NSRect(x: 0, y: 0, width: width, height: 500))
        root.translatesAutoresizingMaskIntoConstraints = false
        root.widthAnchor.constraint(equalToConstant: width).isActive = true

        let sections: [NSView] = [
            makeHeader(),
            makeCard(makeCPUContent()),
            makeCard(makeMemoryContent()),
            makeCard(makeDiskContent()),
            makeCard(makeNetworkContent()),
            makeFooter(),
        ]

#if !APP_STORE
        cpuRanking.onStructureChange = { [weak self] in
            self?.structureDidChange()
        }
        memRanking.onStructureChange = { [weak self] in
            self?.structureDidChange()
        }
#endif

        rootStack = vStack(sections, spacing: 10, alignment: .leading)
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

    /// 面板最终尺寸（用于 popover 与离屏预览）。
    /// 只在结构变化时调用，不再每个 tick 计算。
    var preferredSize: NSSize {
#if DEBUG
        preferredSizeComputationCount += 1
#endif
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

        var views: [NSView] = [titleRow, cpuSpark, coreBars, loadRow]
#if !APP_STORE
        views.append(cpuRanking)
#endif
        let content = vStack(views, spacing: 7)
#if !APP_STORE
        cpuRanking.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
#endif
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

        var views: [NSView] = [titleRow, memBar, grid, swapRow]
#if !APP_STORE
        views.append(memRanking)
#endif
        let content = vStack(views, spacing: 8)
#if !APP_STORE
        memRanking.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
#endif
        return content
    }

    private func legendItem(color: NSColor, title: String, value: NSTextField) -> NSView {
        let dot = DotView(size: 6, color: color)
        let label = makeLabel(title, size: 10, color: .secondaryLabelColor)
        return hStack([dot, label, value], spacing: 4)
    }

    private func makeDiskContent() -> NSView {
        let title = makeLabel("磁盘", size: 11, weight: .medium, color: .labelColor)
        let titleRow = hStack([
            makeSymbol("internaldrive.fill", size: 10, color: Palette.disk),
            title,
            flexibleSpacer(),
            diskValueLabel,
        ], spacing: 6)
        diskMeter.heightAnchor.constraint(equalToConstant: 8).isActive = true
        return vStack([titleRow, diskMeter], spacing: 8)
    }

    private func makeNetworkContent() -> NSView {
        let title = makeLabel("网络", size: 11, weight: .medium, color: .labelColor)
        let upDot = DotView(size: 5, color: Palette.networkUp)
        let downDot = DotView(size: 5, color: Palette.networkDown)
        let titleRow = hStack([
            makeSymbol("network", size: 10, color: .secondaryLabelColor),
            title,
            flexibleSpacer(),
            upDot,
            upLabel,
            downDot,
            downLabel,
        ], spacing: 5)

        networkBars.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return vStack([titleRow, networkBars], spacing: 8)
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
#if APP_STORE
        settingsButton.toolTip = "状态栏组件与刷新设置"
#else
        settingsButton.toolTip = "状态栏组件、进程排行与刷新设置"
#endif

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

    // MARK: - 排行配置

#if !APP_STORE
    /// 设置页 / 启动时同步。只在结构真的变化时重算一次高度。
    func applyRankingOptions(_ options: RankingOptions, notify: Bool = true) {
        let previous = rankingOptions
        rankingOptions = options
        var changed = false
        changed = cpuRanking.configure(
            enabled: options.enabled,
            limit: options.limit,
            expanded: options.enabled ? nil : false,
            notify: false
        ) || changed
        changed = memRanking.configure(
            enabled: options.enabled,
            limit: options.limit,
            expanded: options.enabled ? nil : false,
            notify: false
        ) || changed

        if !options.enabled {
            cpuRanking.update(processes: [])
            memRanking.update(processes: [])
        }

        if changed && previous != options && notify {
            structureDidChange()
        }
    }

    /// 离屏预览 / 调试用：同时设置两张卡片的展开状态。
    func setRankingsExpanded(cpu: Bool, memory: Bool) {
        _ = view
        rankingOptions.enabled = true
        cpuRanking.configure(enabled: true, limit: rankingOptions.limit, expanded: cpu, notify: false)
        memRanking.configure(enabled: true, limit: rankingOptions.limit, expanded: memory, notify: false)
        structureDidChange()
    }

    private func structureDidChange() {
        guard isViewLoaded else { return }
        onPreferredSizeChange?(preferredSize)
    }
#endif

    // MARK: - 数据刷新

    func update(with snapshot: Snapshot, history: [Double]) {
        _ = view
#if !APP_STORE
        let processText = rankingOptions.enabled && snapshot.processCount > 0
            ? " · \(snapshot.processCount) 个进程"
            : ""
        setText(subtitleLabel, "已运行 \(Fmt.uptime(snapshot.uptime))\(processText)")
#else
        setText(subtitleLabel, "已运行 \(Fmt.uptime(snapshot.uptime))")
#endif

        let cpu = snapshot.cpu
        setText(cpuValueLabel, Fmt.percent(cpu))
        setTextColor(cpuValueLabel, cpu >= 0.9 ? .systemRed : (cpu >= 0.75 ? .systemOrange : .labelColor))
        setText(cpuCoreLabel, "\(snapshot.coreCount) 核")
        if cpuSpark.values != history {
            cpuSpark.values = history
        }
        if coreBars.values != snapshot.perCore {
            coreBars.values = snapshot.perCore
        }
        setText(loadLabel, "负载 \(Fmt.load(snapshot.load))")
        setText(splitLabel, "用户 \(Fmt.percent(snapshot.cpuUser)) · 系统 \(Fmt.percent(snapshot.cpuSystem))")

#if !APP_STORE
        if rankingOptions.enabled {
            cpuRanking.update(processes: snapshot.topCPU)
            memRanking.update(processes: snapshot.topMemory)
        }
#endif

        let memory = snapshot.memory
        setText(memValueLabel, Fmt.percent(memory.usage))
        setTextColor(memValueLabel, memory.usage >= 0.9 ? .systemRed : (memory.usage >= 0.8 ? .systemOrange : .labelColor))
        setText(memDetailLabel, "\(Fmt.bytes(memory.used)) / \(Fmt.bytes(memory.total))")

        let free = max(0, Double(memory.total) - Double(memory.used) - Double(memory.cached))
        let segments = [
            StackedBarView.Segment(value: Double(memory.app), color: Palette.memory),
            StackedBarView.Segment(value: Double(memory.wired), color: Palette.wired),
            StackedBarView.Segment(value: Double(memory.compressed), color: Palette.compressed),
            StackedBarView.Segment(value: Double(memory.cached), color: Palette.cached.withAlphaComponent(0.5)),
            StackedBarView.Segment(value: free, color: .clear),
        ]
        memBar.segments = segments

        setText(appLegend, Fmt.bytes(memory.app))
        setText(wiredLegend, Fmt.bytes(memory.wired))
        setText(compressedLegend, Fmt.bytes(memory.compressed))
        setText(cachedLegend, Fmt.bytes(memory.cached))
        setText(swapLabel, "交换 \(Fmt.bytes(memory.swapUsed)) · 压力 \(Fmt.percent(memory.pressure))")

        setText(diskValueLabel, "剩余 \(Fmt.diskBytes(snapshot.disk.free)) · \(Fmt.percent(snapshot.disk.usage)) 已用")
        diskMeter.value = snapshot.disk.usage
        setText(upLabel, "↑ \(Fmt.rate(snapshot.network.up))")
        setText(downLabel, "↓ \(Fmt.rate(snapshot.network.down))")
        appendNetworkHistory(snapshot)
    }

    private func appendNetworkHistory(_ snapshot: Snapshot) {
        guard snapshot.date != lastNetworkSampleDate else { return }
        lastNetworkSampleDate = snapshot.date
        networkDownHistory.append(snapshot.network.down)
        networkUpHistory.append(snapshot.network.up)
        let limit = NetworkBarsView.barCount
        if networkDownHistory.count > limit {
            networkDownHistory.removeFirst(networkDownHistory.count - limit)
        }
        if networkUpHistory.count > limit {
            networkUpHistory.removeFirst(networkUpHistory.count - limit)
        }
        if networkBars.downValues != networkDownHistory {
            networkBars.downValues = networkDownHistory
        }
        if networkBars.upValues != networkUpHistory {
            networkBars.upValues = networkUpHistory
        }
    }

    // MARK: - 控件同步

    func setRefreshLabel(_ seconds: Double) {
        setText(refreshLabel, "每 \(Int(seconds)) 秒刷新")
    }

    // MARK: - 交互

    @objc private func settingsTapped() {
        onOpenSettings?()
    }

    @objc private func quitTapped() {
        onQuit?()
    }
}
