#if !APP_STORE
import AppKit

/// 一张卡片底部的可展开进程排行。
/// 开关关闭时整块隐藏；展开只影响显示行数，是否扫描由 `RankingOptions.enabled` 决定。
final class RankingListView: NSView {

    enum Metric {
        case cpu
        case memory

        var summaryPlaceholder: String {
            switch self {
            case .cpu: return "最忙 —"
            case .memory: return "最大 —"
            }
        }
    }

    /// 结构变化（展开 / 收起、数量变化、数据行数变化）时回调，用于重算面板高度。
    var onStructureChange: (() -> Void)?

    private(set) var isEnabled = true
    private(set) var isExpanded = false
    private(set) var limit = RankingOptions.defaultLimit
    private var processes: [ProcessStat] = []
    private var visibleRowCount = 0

    private let metric: Metric
    private let summaryLabel: NSTextField
    private let chevron: NSImageView
    private let summaryRow: NSView
    private let listStack: NSStackView
    private let rows: [RankingRowView]
    private let contentStack: NSStackView

    init(metric: Metric) {
        self.metric = metric
        summaryLabel = makeLabel(metric.summaryPlaceholder, size: 10, color: .secondaryLabelColor)
        chevron = makeSymbol("chevron.right", size: 8, color: .tertiaryLabelColor, weight: .semibold)

        let iconName = metric == .cpu ? "flame.fill" : "chart.bar.fill"
        let iconColor = metric == .cpu ? NSColor.systemOrange : Palette.wired
        let icon = makeSymbol(iconName, size: 9, color: iconColor)
        let row = hStack([icon, summaryLabel, flexibleSpacer(), chevron], spacing: 4)

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)

        let button = NSButton()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.isTransparent = true
        button.title = ""
        button.focusRingType = .none
        container.addSubview(button)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            row.topAnchor.constraint(equalTo: container.topAnchor),
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            button.topAnchor.constraint(equalTo: container.topAnchor),
            button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        summaryRow = container

        rows = (0..<(RankingOptions.allowedLimits.max() ?? 10)).map { _ in
            RankingRowView(metric: metric)
        }
        listStack = vStack(rows.map(\.root), spacing: 3)
        listStack.isHidden = true

        contentStack = vStack([container, listStack], spacing: 6)

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        button.target = self
        button.action = #selector(toggleTapped)
        button.toolTip = metric == .cpu ? "点击查看 CPU 占用排行" : "点击查看内存占用排行"
        button.setAccessibilityLabel(metric == .cpu ? "CPU 占用排行" : "内存占用排行")

        addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            // NSStackView 的 .width 对齐不会可靠地拉伸无 intrinsic width 的子视图，
            // 显式拉齐摘要行与列表，否则它们会缩在右侧。
            container.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            listStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
        ])

        applyVisibility()
    }

    required init?(coder: NSCoder) { nil }

    // MARK: - 配置

    /// 由设置页 / 启动时调用。`notify` 为 false 时由调用方统一触发一次高度重算。
    @discardableResult
    func configure(enabled: Bool, limit: Int, expanded: Bool? = nil, notify: Bool = true) -> Bool {
        var changed = false
        if isEnabled != enabled {
            isEnabled = enabled
            changed = true
        }
        if self.limit != limit {
            self.limit = limit
            changed = true
        }
        if let expanded, isExpanded != expanded {
            isExpanded = expanded
            changed = true
        }
        isHidden = !enabled
        applyVisibility()
        if changed, notify {
            onStructureChange?()
        }
        return changed
    }

    func setExpanded(_ expanded: Bool, notify: Bool = true) {
        guard isEnabled, isExpanded != expanded else { return }
        isExpanded = expanded
        applyVisibility()
        if notify {
            onStructureChange?()
        }
    }

    // MARK: - 数据

    /// 每个 tick 调用；不主动重算面板高度，只有可见行数真的变化时才通知一次。
    func update(processes: [ProcessStat]) {
        self.processes = processes
        updateSummary()
        guard isEnabled else { return }

        let count = isExpanded ? min(limit, processes.count) : 0
        let rowCountChanged = count != visibleRowCount
        if rowCountChanged {
            visibleRowCount = count
            applyRowVisibility()
        }

        guard isExpanded else { return }
        updateVisibleRows()
        prewarmVisibleIcons()

        if rowCountChanged {
            onStructureChange?()
        }
    }
    // MARK: - 视图状态

    private func applyVisibility() {
        summaryRow.isHidden = !isEnabled
        listStack.isHidden = !(isEnabled && isExpanded)
        updateChevron()

        guard isEnabled, isExpanded else {
            visibleRowCount = 0
            applyRowVisibility()
            return
        }

        visibleRowCount = min(limit, processes.count)
        applyRowVisibility()
        updateVisibleRows()
        prewarmVisibleIcons()
    }

    private func applyRowVisibility() {
        for (index, row) in rows.enumerated() {
            let visible = isEnabled && isExpanded && index < visibleRowCount
            let shouldHide = !visible
            if row.root.isHidden != shouldHide {
                row.root.isHidden = shouldHide
            }
            if !visible {
                row.clear()
            }
        }
    }

    private func updateVisibleRows() {
        guard visibleRowCount > 0 else { return }
        for index in 0..<visibleRowCount {
            let process = processes[index]
            rows[index].update(index: index, process: process, value: valueText(for: process))
            if let icon = AppIconCache.shared.cachedIcon(for: process.pid) {
                rows[index].applyIcon(icon)
            }
        }
    }

    private func valueText(for process: ProcessStat) -> String {
        switch metric {
        case .cpu: return Self.cpuText(process.cpu)
        case .memory: return Fmt.bytes(process.memory)
        }
    }

    private func updateSummary() {
        guard let first = processes.first else {
            setText(summaryLabel, metric.summaryPlaceholder)
            summaryLabel.toolTip = nil
            return
        }
        let name = displayProcessName(first.name)
        switch metric {
        case .cpu:
            setText(summaryLabel, "最忙 \(name) · \(Self.cpuText(first.cpu))")
        case .memory:
            setText(summaryLabel, "最大 \(name) · \(Fmt.bytes(first.memory))")
        }
        if summaryLabel.toolTip != first.name {
            summaryLabel.toolTip = first.name
        }
    }

    private func updateChevron() {
        let name = isExpanded ? "chevron.down" : "chevron.right"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold))
        if chevron.image !== image {
            chevron.image = image
        }
    }

    private func prewarmVisibleIcons() {
        guard isEnabled, isExpanded, visibleRowCount > 0 else { return }
        let pids = rows.prefix(visibleRowCount).compactMap(\.pid)
        guard !pids.isEmpty else { return }

        AppIconCache.shared.prewarm(pids: pids) { [weak self] pid, icon in
            guard let self, self.isEnabled, self.isExpanded else { return }
            guard let row = self.rows.first(where: { $0.pid == pid }) else { return }
            row.applyIcon(icon)
        }
    }

    private static func cpuText(_ cpu: Double) -> String {
        cpu >= 10 ? String(format: "%.0f%%", cpu) : String(format: "%.1f%%", cpu)
    }

    @objc private func toggleTapped() {
        setExpanded(!isExpanded)
    }
}

// MARK: - 单行

private final class RankingRowView {
    let root: NSStackView
    let iconView: NSImageView
    let rankLabel: NSTextField
    let nameLabel: NSTextField
    let valueLabel: NSTextField
    private(set) var pid: pid_t?

    private static let fallbackIcon: NSImage? = NSImage(
        systemSymbolName: "gearshape.fill",
        accessibilityDescription: nil
    )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .regular))

    init(metric: RankingListView.Metric) {
        iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.image = Self.fallbackIcon
        iconView.contentTintColor = .tertiaryLabelColor
        iconView.widthAnchor.constraint(equalToConstant: 14).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 14).isActive = true
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        rankLabel = makeLabel("", size: 9.5, color: .tertiaryLabelColor, mono: true)
        rankLabel.widthAnchor.constraint(equalToConstant: 14).isActive = true

        nameLabel = makeLabel("—", size: 10, color: .secondaryLabelColor)
        valueLabel = makeLabel("—", size: 10, color: .secondaryLabelColor, mono: true)
        valueLabel.alignment = .right
        valueLabel.widthAnchor.constraint(equalToConstant: metric == .memory ? 54 : 46).isActive = true

        root = hStack([iconView, rankLabel, nameLabel, flexibleSpacer(), valueLabel], spacing: 6)
        root.isHidden = true
    }

    func update(index: Int, process: ProcessStat, value: String) {
        if pid != process.pid {
            applyIcon(nil)
        }
        pid = process.pid
        setText(rankLabel, "\(index + 1)")
        let name = displayProcessName(process.name)
        setText(nameLabel, name)
        if nameLabel.toolTip != process.name {
            nameLabel.toolTip = process.name
        }
        setText(valueLabel, value)
    }

    func applyIcon(_ icon: NSImage?) {
        if let icon {
            if iconView.image !== icon {
                iconView.image = icon
                iconView.contentTintColor = nil
            }
        } else {
            iconView.image = Self.fallbackIcon
            iconView.contentTintColor = .tertiaryLabelColor
        }
    }

    func clear() {
        pid = nil
        setText(rankLabel, "")
        setText(nameLabel, "")
        setText(valueLabel, "")
        iconView.image = Self.fallbackIcon
        iconView.contentTintColor = .tertiaryLabelColor
    }
}
#endif
