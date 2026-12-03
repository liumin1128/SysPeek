import AppKit

extension NSPasteboard.PasteboardType {
    static let syspeekComponent = NSPasteboard.PasteboardType("com.deepseek.syspeek.component")
}

enum ComponentZoneKind: String {
    case active
    case available
}

private enum BoardMetrics {
    static let zoneHeight: CGFloat = 120
    static let zoneGap: CGFloat = 10
    static let boardHeight: CGFloat = 250
    static let columns = 3
    static let cardHeight: CGFloat = 40
    static let cardGap: CGFloat = 5
    static let cardTop: CGFloat = 28
    static let sidePadding: CGFloat = 8
    static let previewHeight: CGFloat = 24
}

/// 设置页里的静态示例数据。拖拽卡片使用它绘制，避免设置页额外调用系统 API。
private enum ComponentPreviewData {
    static let snapshot: Snapshot = {
        var snapshot = Snapshot()
        snapshot.cpu = 0.13
        snapshot.cpuUser = 0.08
        snapshot.cpuSystem = 0.05
        snapshot.perCore = [
            0.04, 0.03, 0.02, 0.08, 0.05,
            0.18, 0.24, 0.37, 0.29, 0.20,
            0.16, 0.11, 0.07, 0.05, 0.03,
        ]
        snapshot.coreCount = snapshot.perCore.count

        var memory = MemoryStats(total: 51_539_607_552)
        memory.app = 18 * 1_073_741_824
        memory.wired = 3_700_000_000
        memory.compressed = 900_000_000
        memory.cached = 12_300_000_000
        snapshot.memory = memory
        snapshot.network = NetworkStats(down: 7_000, up: 38_000)
        return snapshot
    }()

    static let cpuHistory: [Double] = (0..<30).map { index in
        let t = Double(index) / 29
        return 0.13 + sin(t * Double.pi * 3.2) * 0.045 + sin(t * Double.pi * 7.1) * 0.015
    }

    static let memoryHistory: [Double] = (0..<30).map { index in
        let t = Double(index) / 29
        return 0.46 + sin(t * Double.pi * 2.6) * 0.035
    }
}

/// 两个拖放区：显示区 / 备选区。
/// 显示区的数组顺序直接映射为状态栏从左到右的顺序。
final class ComponentBoardView: NSView {

    var onComponentsChanged: ((StatusComponents) -> Void)?

    private let activeZone = ComponentZoneView(zone: .active)
    private let availableZone = ComponentZoneView(zone: .available)
    private var components = StatusComponents.standard

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: BoardMetrics.boardHeight)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        addSubview(activeZone)
        addSubview(availableZone)

        activeZone.onDrop = { [weak self] kind, source, index in
            self?.handleDrop(kind, source: source, target: .active, index: index) ?? false
        }
        availableZone.onDrop = { [weak self] kind, source, index in
            self?.handleDrop(kind, source: source, target: .available, index: index) ?? false
        }

        setComponents(components)
    }

    required init?(coder: NSCoder) { nil }

    func setComponents(_ components: StatusComponents) {
        self.components = components
        rebuildZones()
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        activeZone.frame = NSRect(x: 0, y: 0, width: width, height: BoardMetrics.zoneHeight)
        availableZone.frame = NSRect(
            x: 0,
            y: BoardMetrics.zoneHeight + BoardMetrics.zoneGap,
            width: width,
            height: BoardMetrics.zoneHeight
        )
    }

    private func rebuildZones() {
        activeZone.setItems(components.order)
        let active = Set(components.order)
        availableZone.setItems(StatusComponentKind.allCases.filter { !active.contains($0) })
    }

    private func handleDrop(
        _ kind: StatusComponentKind,
        source: ComponentZoneKind,
        target: ComponentZoneKind,
        index: Int
    ) -> Bool {
        var order = components.order

        switch target {
        case .active:
            if let oldIndex = order.firstIndex(of: kind) {
                order.remove(at: oldIndex)
                var targetIndex = index
                if oldIndex < targetIndex { targetIndex -= 1 }
                targetIndex = min(max(0, targetIndex), order.count)
                order.insert(kind, at: targetIndex)
            } else {
                let targetIndex = min(max(0, index), order.count)
                order.insert(kind, at: targetIndex)
            }
        case .available:
            guard source == .active, let oldIndex = order.firstIndex(of: kind) else {
                return false
            }
            order.remove(at: oldIndex)
        }

        let updated = StatusComponents(order: order)
        guard updated != components else { return false }
        components = updated

        // 等拖拽会话结束再重建卡片，避免在 performDragOperation 中移除拖拽源
        DispatchQueue.main.async { [weak self] in
            self?.rebuildZones()
        }
        onComponentsChanged?(updated)
        return true
    }
}

// MARK: - 拖放区

final class ComponentZoneView: NSView {

    var onDrop: ((StatusComponentKind, ComponentZoneKind, Int) -> Bool)?

    let zone: ComponentZoneKind
    private let titleLabel: NSTextField
    private let hintLabel: NSTextField
    private let emptyLabel: NSTextField

    private var items: [StatusComponentKind] = []
    private var cards: [ComponentPreviewCardView] = []
    private var cardFrames: [NSRect] = []
    private var dropIndex: Int?
    private var isDropTarget = false

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(zone: ComponentZoneKind) {
        self.zone = zone
        titleLabel = makeLabel(
            zone == .active ? "显示区" : "备选区",
            size: 10.5,
            weight: .semibold,
            color: .labelColor
        )
        hintLabel = makeLabel(
            zone == .active ? "拖动排序 · 拖到下方移除" : "拖到上方添加 · 拖下来移除",
            size: 9,
            color: .tertiaryLabelColor
        )
        emptyLabel = makeLabel(
            zone == .active ? "把下方组件拖到这里" : "全部组件已显示",
            size: 9.5,
            color: .tertiaryLabelColor
        )
        super.init(frame: .zero)

        registerForDraggedTypes([.syspeekComponent])
        addSubview(titleLabel)
        addSubview(hintLabel)
        addSubview(emptyLabel)

        hintLabel.alignment = .right
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func setItems(_ items: [StatusComponentKind]) {
        self.items = items
        isDropTarget = false
        dropIndex = nil
        cards.forEach { $0.removeFromSuperview() }
        cards = items.map { kind in
            let card = ComponentPreviewCardView(kind: kind, zone: zone)
            addSubview(card)
            return card
        }
        emptyLabel.isHidden = !items.isEmpty
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()

        titleLabel.frame = NSRect(x: 10, y: 6, width: 110, height: 14)
        hintLabel.frame = NSRect(x: max(10, bounds.width - 220), y: 7, width: 210, height: 13)

        let contentRect = NSRect(
            x: BoardMetrics.sidePadding,
            y: BoardMetrics.cardTop,
            width: bounds.width - BoardMetrics.sidePadding * 2,
            height: 85
        )
        emptyLabel.frame = NSRect(
            x: contentRect.minX,
            y: contentRect.midY - 8,
            width: contentRect.width,
            height: 16
        )

        let cardWidth = (contentRect.width - BoardMetrics.cardGap * CGFloat(BoardMetrics.columns - 1))
            / CGFloat(BoardMetrics.columns)
        cardFrames = []
        for (index, card) in cards.enumerated() {
            let row = index / BoardMetrics.columns
            let column = index % BoardMetrics.columns
            let frame = NSRect(
                x: contentRect.minX + CGFloat(column) * (cardWidth + BoardMetrics.cardGap),
                y: BoardMetrics.cardTop + CGFloat(row) * (BoardMetrics.cardHeight + BoardMetrics.cardGap),
                width: cardWidth,
                height: BoardMetrics.cardHeight
            )
            card.frame = frame
            cardFrames.append(frame)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        Palette.cardFill.setFill()
        card.fill()

        if isDropTarget {
            NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
            card.lineWidth = 1.5
        } else {
            Palette.cardStroke.setStroke()
            card.lineWidth = 1
        }
        card.stroke()

        if items.isEmpty {
            let placeholder = NSBezierPath(
                roundedRect: NSRect(
                    x: BoardMetrics.sidePadding,
                    y: BoardMetrics.cardTop,
                    width: bounds.width - BoardMetrics.sidePadding * 2,
                    height: 85
                ),
                xRadius: 8,
                yRadius: 8
            )
            let dash: [CGFloat] = [4, 3]
            placeholder.setLineDash(dash, count: dash.count, phase: 0)
            NSColor.tertiaryLabelColor.withAlphaComponent(0.35).setStroke()
            placeholder.lineWidth = 1
            placeholder.stroke()
        }

        if isDropTarget, zone == .active, let index = dropIndex {
            let rect: NSRect
            if cardFrames.isEmpty {
                rect = NSRect(x: BoardMetrics.sidePadding, y: BoardMetrics.cardTop, width: 2, height: BoardMetrics.cardHeight)
            } else if index < cardFrames.count {
                let frame = cardFrames[index]
                rect = NSRect(x: frame.minX - 3, y: frame.minY + 3, width: 2, height: frame.height - 6)
            } else {
                let frame = cardFrames[cardFrames.count - 1]
                rect = NSRect(x: frame.maxX + 2, y: frame.minY + 3, width: 2, height: frame.height - 6)
            }
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
        }
    }

    // MARK: 拖放

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard payload(from: sender.draggingPasteboard) != nil else { return [] }
        isDropTarget = true
        updateDropIndex(at: convert(sender.draggingLocation, from: nil))
        needsDisplay = true
        return .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard payload(from: sender.draggingPasteboard) != nil else { return [] }
        updateDropIndex(at: convert(sender.draggingLocation, from: nil))
        needsDisplay = true
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        clearDropState()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        payload(from: sender.draggingPasteboard) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let (kind, source) = payload(from: sender.draggingPasteboard) else {
            clearDropState()
            return false
        }
        let index = dropIndex ?? items.count
        let handled = onDrop?(kind, source, index) ?? false
        clearDropState()
        return handled
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        clearDropState()
    }

    private func clearDropState() {
        isDropTarget = false
        dropIndex = nil
        needsDisplay = true
    }

    private func payload(from pasteboard: NSPasteboard) -> (StatusComponentKind, ComponentZoneKind)? {
        guard let raw = pasteboard.string(forType: .syspeekComponent) else { return nil }
        let parts = raw.split(separator: "|")
        guard parts.count == 2,
              let kind = StatusComponentKind(rawValue: String(parts[0])),
              let source = ComponentZoneKind(rawValue: String(parts[1])) else {
            return nil
        }
        return (kind, source)
    }

    private func updateDropIndex(at point: NSPoint) {
        guard !items.isEmpty else {
            dropIndex = 0
            return
        }

        let rowHeight = BoardMetrics.cardHeight + BoardMetrics.cardGap
        let maxRow = (items.count - 1) / BoardMetrics.columns

        if point.y < BoardMetrics.cardTop {
            dropIndex = 0
            return
        }
        if point.y > BoardMetrics.cardTop + CGFloat(maxRow + 1) * rowHeight {
            dropIndex = items.count
            return
        }

        var row = Int((point.y - BoardMetrics.cardTop) / rowHeight)
        row = min(max(0, row), maxRow)

        let rowStart = row * BoardMetrics.columns
        let rowEnd = min(rowStart + BoardMetrics.columns, items.count)
        var offset = 0
        for index in rowStart..<rowEnd where point.x > cardFrames[index].midX {
            offset += 1
        }
        dropIndex = min(items.count, rowStart + offset)
    }
}

// MARK: - 实际组件预览卡片

final class ComponentPreviewCardView: NSView, NSDraggingSource {

    let kind: StatusComponentKind
    let zone: ComponentZoneKind

    private var mouseDownLocation: NSPoint?
    private var dragStarted = false
    private var previewImage: NSImage?
    private var previewIsDark: Bool?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(kind: StatusComponentKind, zone: ComponentZoneKind) {
        self.kind = kind
        self.zone = zone
        super.init(frame: .zero)
        setAccessibilityLabel("\(kind.title)，可拖动")
        setAccessibilityHelp("拖动调整状态栏顺序，或拖到备选区移除")
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        previewImage = nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let active = zone == .active
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        if active {
            NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        } else {
            Palette.cardFill.setFill()
        }
        card.fill()

        (active ? NSColor.controlAccentColor.withAlphaComponent(0.4) : Palette.cardStroke).setStroke()
        card.lineWidth = 1
        card.stroke()

        let image = componentImage()
        let targetHeight = BoardMetrics.previewHeight
        let scale = targetHeight / image.size.height
        let targetWidth = image.size.width * scale
        let imageRect = NSRect(
            x: (bounds.width - targetWidth) / 2,
            y: 2,
            width: targetWidth,
            height: targetHeight
        )
        image.draw(in: imageRect)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 8, weight: .regular),
            .foregroundColor: active
                ? NSColor.secondaryLabelColor
                : NSColor.tertiaryLabelColor,
        ]
        let caption = kind.title as NSString
        let size = caption.size(withAttributes: attributes)
        caption.draw(
            at: NSPoint(x: (bounds.width - size.width) / 2, y: bounds.height - size.height - 3),
            withAttributes: attributes
        )
    }

    private func componentImage() -> NSImage {
        let dark = effectiveAppearance.isDark
        if let previewImage, previewIsDark == dark {
            return previewImage
        }

        let baseInk: NSColor = dark ? .white : .black
        let ink = zone == .active ? baseInk : baseInk.withAlphaComponent(0.62)
        let image = StatusBarRenderer.image(
            components: StatusComponents(order: [kind]),
            snapshot: ComponentPreviewData.snapshot,
            cpuHistory: ComponentPreviewData.cpuHistory,
            memoryHistory: ComponentPreviewData.memoryHistory,
            ink: ink,
            template: false
        )
        previewImage = image
        previewIsDark = dark
        return image
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = event.locationInWindow
        dragStarted = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted, let start = mouseDownLocation else { return }
        let dx = event.locationInWindow.x - start.x
        let dy = event.locationInWindow.y - start.y
        guard dx * dx + dy * dy > 9 else { return }

        dragStarted = true
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(
            "\(kind.rawValue)|\(zone.rawValue)",
            forType: .syspeekComponent
        )

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        draggingItem.setDraggingFrame(bounds, contents: snapshot())

        let session = beginDraggingSession(with: [draggingItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        NSCursor.closedHand.set()
    }

    private func snapshot() -> NSImage {
        let image = NSImage(size: bounds.size)
        image.lockFocus()
        draw(bounds)
        image.unlockFocus()
        return image
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .move
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
        true
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragStarted = false
        mouseDownLocation = nil
        NSCursor.openHand.set()
    }
}
