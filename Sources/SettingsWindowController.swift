import AppKit

final class SettingsWindowController: NSWindowController {

    var onComponentsChanged: ((StatusComponents) -> Void)?
    var onIntervalChanged: ((Double) -> Void)?

    private let settingsViewController: SettingsViewController

    init(components: StatusComponents, interval: Double) {
        let controller = SettingsViewController(components: components, interval: interval)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 500),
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

    private let pageWidth: CGFloat = 380
    private let contentWidth: CGFloat = 344

    private var components: StatusComponents
    private var interval: Double
    private var snapshot: Snapshot?
    private var cpuHistory: [Double] = []
    private var memoryHistory: [Double] = []

    private let previewView = StatusPreviewView()
    private let countLabel = makeLabel("", size: 10, color: .tertiaryLabelColor, mono: true)
    private let intervalButton = NSPopUpButton()
    private var checkboxes: [Int: NSButton] = [:]
    private var rootStack: NSStackView!

    init(components: StatusComponents, interval: Double) {
        self.components = components
        self.interval = interval
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = SettingsBackgroundView(frame: NSRect(x: 0, y: 0, width: pageWidth, height: 500))
        root.translatesAutoresizingMaskIntoConstraints = false
        root.widthAnchor.constraint(equalToConstant: pageWidth).isActive = true

        let header = makeHeader()
        let preview = makePreviewSection()
        let sectionTitle = makeLabel("状态栏组件", size: 11, weight: .semibold, color: .labelColor)
        let checkboxList = makeCheckboxList()
        let separator = HairlineView()
        separator.heightAnchor.constraint(equalToConstant: 1).isActive = true
        let intervalSection = makeIntervalSection()
        let note = makeNote()
        let footer = makeFooter()

        rootStack = vStack(
            [header, preview, sectionTitle, checkboxList, separator, intervalSection, note, footer],
            spacing: 12,
            alignment: .leading
        )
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
        syncControls()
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
        let subtitle = makeLabel("自由组合菜单栏组件，状态栏未启用项不采样", size: 10, color: .secondaryLabelColor)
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

    private func makeCheckboxList() -> NSView {
        let items: [(String, String)] = [
            ("CPU 百分比", "显示 CPU 总占用百分比"),
            ("CPU 折线图", "显示最近 30 次采样的 CPU 波动"),
            ("CPU 核心柱状图", "显示所有核心的并列占用柱"),
            ("内存压力百分比", "内存压力 =（联动 + 压缩 + Swap）/ 总内存"),
            ("内存压力折线图", "显示最近 30 次采样的内存压力波动"),
            ("网络上行 / 下行", "上下两行显示 ↑ 上行、↓ 下行速率"),
        ]

        var rows: [NSView] = []
        for (index, item) in items.enumerated() {
            let button = NSButton(checkboxWithTitle: item.0, target: self, action: #selector(checkboxChanged(_:)))
            button.tag = index
            button.font = .systemFont(ofSize: 12)
            button.alignment = .left
            button.imagePosition = .imageLeading
            button.toolTip = item.1
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 22).isActive = true
            checkboxes[index] = button
            rows.append(button)
        }
        return vStack(rows, spacing: 6, alignment: .leading)
    }

    private func makeIntervalSection() -> NSView {
        let title = makeLabel("数据刷新间隔", size: 11, weight: .medium, color: .labelColor)

        intervalButton.addItems(withTitles: ["1 秒", "2 秒", "5 秒"])
        for (index, seconds) in [1, 2, 5].enumerated() {
            intervalButton.item(at: index)?.tag = seconds
        }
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
        let note = NSTextField(wrappingLabelWithString: "刷新间隔同时是系统 API 的采样频率；面板关闭时，未启用的组件不采样，全部关闭则完全停止。面板打开时会全量采样供详情面板使用。折线图按窗口峰值自适应，低负载时也能看到波动。全部关闭后状态栏保留静态入口图标。")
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
        countLabel.stringValue = "\(enabled) / 6 项"
        let image = StatusBarRenderer.image(
            components: components,
            snapshot: snapshot,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory,
            ink: .white,
            template: false
        )
        previewView.image = image
    }

    private var enabledCount: Int {
        var count = 0
        if components.cpuText { count += 1 }
        if components.cpuSparkline { count += 1 }
        if components.cpuCores { count += 1 }
        if components.memoryText { count += 1 }
        if components.memorySparkline { count += 1 }
        if components.network { count += 1 }
        return count
    }

    // MARK: 控件同步

    private func syncControls() {
        let states: [Bool] = [
            components.cpuText,
            components.cpuSparkline,
            components.cpuCores,
            components.memoryText,
            components.memorySparkline,
            components.network,
        ]
        for (index, value) in states.enumerated() {
            checkboxes[index]?.state = value ? .on : .off
        }
        intervalButton.selectItem(withTag: Int(interval.rounded()))
    }

    private func componentsFromControls() -> StatusComponents {
        func isOn(_ index: Int) -> Bool {
            checkboxes[index]?.state == .on
        }
        return StatusComponents(
            cpuText: isOn(0),
            cpuSparkline: isOn(1),
            cpuCores: isOn(2),
            memoryText: isOn(3),
            memorySparkline: isOn(4),
            network: isOn(5)
        )
    }

    // MARK: 交互

    @objc private func checkboxChanged(_ sender: NSButton) {
        components = componentsFromControls()
        onComponentsChanged?(components)
        updatePreview()
    }

    @objc private func intervalChanged(_ sender: NSPopUpButton) {
        let value = Double(sender.selectedItem?.tag ?? 1)
        interval = value
        onIntervalChanged?(value)
    }

    @objc private func resetDefaults() {
        components = .standard
        interval = 1
        syncControls()
        onComponentsChanged?(components)
        onIntervalChanged?(interval)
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
