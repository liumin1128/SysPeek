import AppKit

final class SettingsWindowController: NSWindowController {

    var onComponentsChanged: ((StatusComponents) -> Void)?
    var onIntervalChanged: ((Double) -> Void)?
#if !APP_STORE
    var onRankingsChanged: ((RankingOptions) -> Void)?
#endif

    private let settingsViewController: SettingsViewController

    init(components: StatusComponents, interval: Double, rankings: RankingOptions) {
        let controller = SettingsViewController(
            components: components,
            interval: interval,
            rankings: rankings
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 620),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "SysPeek 设置"
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.contentViewController = controller
        window.setContentSize(controller.preferredSize)
        window.center()

        settingsViewController = controller
        super.init(window: window)

        controller.onComponentsChanged = { [weak self] value in
            self?.onComponentsChanged?(value)
        }
        controller.onIntervalChanged = { [weak self] value in
            self?.onIntervalChanged?(value)
        }
#if !APP_STORE
        controller.onRankingsChanged = { [weak self] value in
            self?.onRankingsChanged?(value)
        }
#endif
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        settingsViewController.refreshPreview()
    }

    func updateData(snapshot: Snapshot?, cpuHistory: [Double], memoryHistory: [Double]) {
        settingsViewController.updateData(
            snapshot: snapshot,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory
        )
    }
}

// MARK: - 设置页

final class SettingsViewController: NSViewController {

    var onComponentsChanged: ((StatusComponents) -> Void)?
    var onIntervalChanged: ((Double) -> Void)?
#if !APP_STORE
    var onRankingsChanged: ((RankingOptions) -> Void)?
#endif

    private let pageWidth: CGFloat = 380
    private let contentWidth: CGFloat = 344

    private var components: StatusComponents
    private var interval: Double
    private var rankings: RankingOptions
    private var snapshot: Snapshot?
    private var cpuHistory: [Double] = []
    private var memoryHistory: [Double] = []

    private let previewView = StatusPreviewView()
    private let previewCanvas = StatusBarRenderer.Canvas()
    private let countLabel = makeLabel("", size: 10, color: .tertiaryLabelColor, mono: true)
    private let intervalButton = NSPopUpButton()
    private let board = ComponentBoardView()
    private var rootStack: NSStackView!

#if !APP_STORE
    private let rankingToggle = NSButton()
    private let rankingLimitButton = NSPopUpButton()
#endif

    init(components: StatusComponents, interval: Double, rankings: RankingOptions) {
        self.components = components
        self.interval = interval
        self.rankings = rankings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = SettingsBackgroundView(frame: NSRect(x: 0, y: 0, width: pageWidth, height: 620))
        root.translatesAutoresizingMaskIntoConstraints = false
        root.widthAnchor.constraint(equalToConstant: pageWidth).isActive = true

        var sections: [NSView] = [
            makeHeader(),
            makePreviewSection(),
            makeBoardSection(),
            HairlineView(),
        ]
#if !APP_STORE
        sections.append(makeRankingSection())
        sections.append(HairlineView())
#endif
        sections.append(makeIntervalSection())
        sections.append(makeNote())
        sections.append(makeFooter())

        for separator in sections where separator is HairlineView {
            separator.heightAnchor.constraint(equalToConstant: 1).isActive = true
        }

        rootStack = vStack(sections, spacing: 12, alignment: .leading)
        root.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            rootStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            rootStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
        ])
        for item in rootStack.arrangedSubviews {
            item.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        }

        view = root
        updatePreview()
    }

    var preferredSize: NSSize {
        view.layoutSubtreeIfNeeded()
        return NSSize(width: pageWidth, height: ceil(rootStack.fittingSize.height + 36))
    }

    // MARK: 构建

    private func makeHeader() -> NSView {
        let badge = BadgeView(symbol: "slider.horizontal.3")
        let title = makeLabel("状态栏设置", size: 15, weight: .semibold, color: .labelColor)
#if APP_STORE
        let subtitle = makeLabel("状态栏组件；未启用项不采样", size: 10, color: .secondaryLabelColor)
#else
        let subtitle = makeLabel("状态栏组件与进程排行；未启用项不采样", size: 10, color: .secondaryLabelColor)
#endif
        let textStack = vStack([title, subtitle], spacing: 2, alignment: .leading)
        return hStack([badge, textStack, flexibleSpacer()], spacing: 10)
    }

    private func makePreviewSection() -> NSView {
        let title = makeLabel("状态栏预览", size: 10, weight: .medium, color: .secondaryLabelColor)
        let titleRow = hStack([title, flexibleSpacer(), countLabel], spacing: 6)

        let card = CardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        previewView.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(previewView)
        NSLayoutConstraint.activate([
            previewView.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            previewView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            previewView.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            previewView.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
            previewView.heightAnchor.constraint(equalToConstant: 34),
        ])

        return vStack([titleRow, card], spacing: 6)
    }

    private func makeBoardSection() -> NSView {
        let title = makeLabel("状态栏组件", size: 11, weight: .semibold, color: .labelColor)
        let hint = makeLabel("拖动排序 · 顺序即状态栏从左到右", size: 9, color: .tertiaryLabelColor)
        let titleRow = hStack([title, flexibleSpacer(), hint], spacing: 6)

        board.onComponentsChanged = { [weak self] components in
            self?.handleBoardChange(components)
        }
        board.setComponents(components)

        let note = makeLabel("组件卡片用静态示例数据绘制；顶部预览为实时状态", size: 9, color: .tertiaryLabelColor)
        return vStack([titleRow, board, note], spacing: 6)
    }

#if !APP_STORE
    private func makeRankingSection() -> NSView {
        let title = makeLabel("主面板排行", size: 11, weight: .semibold, color: .labelColor)

        rankingToggle.setButtonType(.switch)
        rankingToggle.title = "显示 CPU / 内存进程排行"
        rankingToggle.font = .systemFont(ofSize: 11)
        rankingToggle.target = self
        rankingToggle.action = #selector(rankingToggled(_:))
        rankingToggle.state = rankings.enabled ? .on : .off

        let limitLabel = makeLabel("展开行数", size: 10.5, color: .secondaryLabelColor)
        rankingLimitButton.addItems(withTitles: RankingOptions.allowedLimits.map(String.init))
        for (index, limit) in RankingOptions.allowedLimits.enumerated() {
            rankingLimitButton.item(at: index)?.tag = limit
        }
        rankingLimitButton.selectItem(withTag: rankings.limit)
        rankingLimitButton.controlSize = .small
        rankingLimitButton.font = .systemFont(ofSize: 11)
        rankingLimitButton.target = self
        rankingLimitButton.action = #selector(rankingLimitChanged(_:))
        rankingLimitButton.translatesAutoresizingMaskIntoConstraints = false
        rankingLimitButton.widthAnchor.constraint(equalToConstant: 70).isActive = true
        rankingLimitButton.isEnabled = rankings.enabled

        let limitRow = hStack([limitLabel, flexibleSpacer(), rankingLimitButton], spacing: 8)
        let hint = makeLabel("关闭后不扫描进程；打开后点击面板的「最忙 / 最大」展开", size: 9, color: .tertiaryLabelColor)
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 2
        hint.usesSingleLineMode = false
        hint.preferredMaxLayoutWidth = contentWidth

        let titleRow = hStack([title, flexibleSpacer()], spacing: 6)
        let toggleRow = hStack([rankingToggle, flexibleSpacer()], spacing: 6)
        let hintRow = hStack([hint, flexibleSpacer()], spacing: 6)
        return vStack([titleRow, toggleRow, limitRow, hintRow], spacing: 7)
    }
#endif

    private func makeIntervalSection() -> NSView {
        let title = makeLabel("数据刷新间隔", size: 11, weight: .medium, color: .labelColor)

        intervalButton.addItems(withTitles: ["1 秒", "2 秒", "5 秒"])
        for (index, seconds) in [1, 2, 5].enumerated() {
            intervalButton.item(at: index)?.tag = seconds
        }
        intervalButton.selectItem(withTag: Int(interval))
        intervalButton.controlSize = .small
        intervalButton.font = .systemFont(ofSize: 11)
        intervalButton.bezelStyle = .rounded
        intervalButton.target = self
        intervalButton.action = #selector(intervalChanged(_:))
        intervalButton.translatesAutoresizingMaskIntoConstraints = false
        intervalButton.widthAnchor.constraint(equalToConstant: 86).isActive = true

        let row = hStack([title, flexibleSpacer(), intervalButton], spacing: 8)
        return row
    }

    private func makeNote() -> NSView {
#if APP_STORE
        let text = "刷新间隔同时是系统 API 的采样频率；面板关闭时，未启用的组件不采样，全部关闭则完全停止。面板打开时按需采样，磁盘容量每 30 秒刷新一次。CPU 折线按窗口峰值自适应；内存折线固定 0–100%，和文字数值一致。全部关闭后状态栏保留静态入口图标。"
#else
        let text = "刷新间隔同时是系统 API 的采样频率；面板关闭时，未启用的组件不采样，全部关闭则完全停止。面板打开时按需采样：排行关闭时不读取进程，磁盘容量每 30 秒刷新一次。CPU 折线按窗口峰值自适应；内存折线固定 0–100%，和文字数值一致。全部关闭后状态栏保留静态入口图标。"
#endif
        let note = NSTextField(wrappingLabelWithString: text)
        note.font = .systemFont(ofSize: 10)
        note.textColor = .tertiaryLabelColor
        note.maximumNumberOfLines = 0
        note.preferredMaxLayoutWidth = contentWidth
        note.translatesAutoresizingMaskIntoConstraints = false
        return note
    }

    private func makeFooter() -> NSView {
        let reset = NSButton(title: "恢复默认", target: self, action: #selector(resetDefaults))
        reset.isBordered = false
        reset.font = .systemFont(ofSize: 11)
        reset.contentTintColor = .secondaryLabelColor

        let done = NSButton(title: "完成", target: self, action: #selector(closeSettings))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        done.font = .systemFont(ofSize: 12)

        return hStack([reset, flexibleSpacer(), done], spacing: 8)
    }

    // MARK: 数据

    func updateData(snapshot: Snapshot?, cpuHistory: [Double], memoryHistory: [Double]) {
        self.snapshot = snapshot
        self.cpuHistory = cpuHistory
        self.memoryHistory = memoryHistory
        if view.window?.isVisible == true {
            updatePreview()
        }
    }

    func refreshPreview() {
        updatePreview()
    }

    private func updatePreview() {
        guard isViewLoaded else { return }
        let enabled = enabledCount
        setText(countLabel, "\(enabled) / 6 项")
        let image = previewCanvas.render(
            components: components,
            snapshot: snapshot,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory,
            ink: .white,
            template: false,
            signature: StatusBarRenderer.signature(
                components: components,
                snapshot: snapshot,
                cpuHistory: cpuHistory,
                memoryHistory: memoryHistory
            )
        )
        previewView.image = image
    }

    private var enabledCount: Int {
        components.order.count
    }

    private func handleBoardChange(_ components: StatusComponents) {
        guard self.components != components else { return }
        self.components = components
        onComponentsChanged?(components)
        updatePreview()
    }

    // MARK: 交互

    @objc private func intervalChanged(_ sender: NSPopUpButton) {
        let value = Double(sender.selectedItem?.tag ?? 1)
        interval = value
        onIntervalChanged?(value)
    }

#if !APP_STORE
    @objc private func rankingToggled(_ sender: NSButton) {
        rankings.enabled = sender.state == .on
        rankingLimitButton.isEnabled = rankings.enabled
        onRankingsChanged?(rankings)
    }

    @objc private func rankingLimitChanged(_ sender: NSPopUpButton) {
        let value = sender.selectedItem?.tag ?? RankingOptions.defaultLimit
        rankings.limit = RankingOptions.allowedLimits.contains(value)
            ? value
            : RankingOptions.defaultLimit
        onRankingsChanged?(rankings)
    }
#endif

    @objc private func resetDefaults() {
        components = .standard
        interval = 1
        board.setComponents(components)
        intervalButton.selectItem(withTag: 1)
        onComponentsChanged?(components)
        onIntervalChanged?(interval)
#if !APP_STORE
        rankings = .standard
        rankingToggle.state = .on
        rankingLimitButton.selectItem(withTag: RankingOptions.defaultLimit)
        rankingLimitButton.isEnabled = true
        onRankingsChanged?(rankings)
#endif
        updatePreview()
    }

    @objc private func closeSettings() {
        view.window?.performClose(nil)
    }
}

// MARK: - 状态栏预览

final class StatusPreviewView: NSView {

    var image: NSImage? {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 34)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.10, green: 0.10, blue: 0.115, alpha: 1).setFill()
        path.fill()

        if let gradient = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.055),
            NSColor.white.withAlphaComponent(0.0),
        ]) {
            gradient.draw(in: path, angle: -90)
        }

        NSColor.white.withAlphaComponent(0.08).setStroke()
        path.lineWidth = 1
        path.stroke()

        guard let image, image.size.width > 0 else { return }
        let maxWidth = max(1, bounds.width - 24)
        let scale = min(1, maxWidth / image.size.width)
        let width = image.size.width * scale
        let height = image.size.height * scale
        image.draw(in: NSRect(
            x: 12,
            y: bounds.midY - height / 2,
            width: width,
            height: height
        ))
    }
}

// MARK: - 设置窗口背景

final class SettingsBackgroundView: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.isDark
        let top = dark
            ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.145, alpha: 1)
            : NSColor(srgbRed: 0.975, green: 0.978, blue: 0.988, alpha: 1)
        let bottom = dark
            ? NSColor(srgbRed: 0.075, green: 0.077, blue: 0.09, alpha: 1)
            : NSColor(srgbRed: 0.93, green: 0.94, blue: 0.955, alpha: 1)
        NSGradient(starting: top, ending: bottom)?.draw(in: bounds, angle: -90)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
