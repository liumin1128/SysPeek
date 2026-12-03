import AppKit

extension NSPasteboard.PasteboardType {
    static let syspeekComponent = NSPasteboard.PasteboardType("com.deepseek.syspeek.component")
}

enum ComponentZoneKind: String {
    case active
    case available
}

private enum BoardMetrics {
    static let zoneHeight: CGFloat = 96
    static let zoneGap: CGFloat = 10
    static let boardHeight: CGFloat = 202
    static let columns = 3
    static let chipHeight: CGFloat = 28
    static let chipGap: CGFloat = 6
    static let chipTop: CGFloat = 30
    static let sidePadding: CGFloat = 8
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

    func handleDrop(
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

        // 等拖拽会话结束再重建 chip，避免在 performDragOperation 中移除拖拽源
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
    private var chips: [ComponentChipView] = []
    private var chipFrames: [NSRect] = []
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
        chips.forEach { $0.removeFromSuperview() }
        chips = items.map { kind in
            let chip = ComponentChipView(kind: kind, zone: zone)
            addSubview(chip)
            return chip
        }
        emptyLabel.isHidden = !items.isEmpty
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()

        titleLabel.frame = NSRect(x: 10, y: 6, width: 110, height: 14)
        hintLabel.frame = NSRect(x: max(10, bounds.width - 210), y: 7, width: 200, height: 13)

        let contentRect = NSRect(
            x: BoardMetrics.sidePadding,
            y: BoardMetrics.chipTop,
            width: bounds.width - BoardMetrics.sidePadding * 2,
            height: 58
        )
        emptyLabel.frame = NSRect(x: contentRect.minX, y: contentRect.midY - 8, width: contentRect.width, height: 16)

        let chipWidth = (contentRect.width - BoardMetrics.chipGap * CGFloat(BoardMetrics.columns - 1))
            / CGFloat(BoardMetrics.columns)
        chipFrames = []
        for (index, chip) in chips.enumerated() {
            let row = index / BoardMetrics.columns
            let column = index % BoardMetrics.columns
            let frame = NSRect(
                x: contentRect.minX + CGFloat(column) * (chipWidth + BoardMetrics.chipGap),
                y: BoardMetrics.chipTop + CGFloat(row) * (BoardMetrics.chipHeight + BoardMetrics.chipGap),
                width: chipWidth,
                height: BoardMetrics.chipHeight
            )
            chip.frame = frame
            chipFrames.append(frame)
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
                    y: BoardMetrics.chipTop,
                    width: bounds.width - BoardMetrics.sidePadding * 2,
                    height: 58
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
            if chipFrames.isEmpty {
                rect = NSRect(x: BoardMetrics.sidePadding, y: BoardMetrics.chipTop, width: 2, height: BoardMetrics.chipHeight)
            } else if index < chipFrames.count {
                let frame = chipFrames[index]
                rect = NSRect(x: frame.minX - 3, y: frame.minY + 2, width: 2, height: frame.height - 4)
            } else {
                let frame = chipFrames[chipFrames.count - 1]
                rect = NSRect(x: frame.maxX + 2, y: frame.minY + 2, width: 2, height: frame.height - 4)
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

        let rowHeight = BoardMetrics.chipHeight + BoardMetrics.chipGap
        let maxRow = (items.count - 1) / BoardMetrics.columns

        if point.y < BoardMetrics.chipTop {
            dropIndex = 0
            return
        }
        if point.y > BoardMetrics.chipTop + CGFloat(maxRow + 1) * rowHeight {
            dropIndex = items.count
            return
        }

        var row = Int((point.y - BoardMetrics.chipTop) / rowHeight)
        row = min(max(0, row), maxRow)

        let rowStart = row * BoardMetrics.columns
        let rowEnd = min(rowStart + BoardMetrics.columns, items.count)
        var offset = 0
        for index in rowStart..<rowEnd where point.x > chipFrames[index].midX {
            offset += 1
        }
        dropIndex = min(items.count, rowStart + offset)
    }
}

// MARK: - 可拖动 chip

final class ComponentChipView: NSView, NSDraggingSource {

    let kind: StatusComponentKind
    let zone: ComponentZoneKind

    private var mouseDownLocation: NSPoint?
    private var dragStarted = false

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(kind: StatusComponentKind, zone: ComponentZoneKind) {
        self.kind = kind
        self.zone = zone
        super.init(frame: .zero)
        setAccessibilityLabel("\(kind.title)，可拖动")
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let active = zone == .active
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        if active {
            NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        } else {
            Palette.cardFill.setFill()
        }
        path.fill()
        (active ? NSColor.controlAccentColor.withAlphaComponent(0.35) : Palette.cardStroke).setStroke()
        path.lineWidth = 1
        path.stroke()

        let gripColor = active
            ? NSColor.labelColor.withAlphaComponent(0.38)
            : NSColor.secondaryLabelColor.withAlphaComponent(0.4)
        gripColor.setFill()
        for row in 0..<3 {
            for column in 0..<2 {
                let dot = NSRect(
                    x: 8 + CGFloat(column) * 3.2,
                    y: bounds.midY - 4.2 + CGFloat(row) * 4.2,
                    width: 1.6,
                    height: 1.6
                )
                NSBezierPath(ovalIn: dot).fill()
            }
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: active ? NSColor.labelColor : NSColor.secondaryLabelColor,
        ]
        let title = kind.title as NSString
        let size = title.size(withAttributes: attributes)
        title.draw(
            at: NSPoint(x: 20, y: bounds.midY - size.height / 2),
            withAttributes: attributes
        )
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
