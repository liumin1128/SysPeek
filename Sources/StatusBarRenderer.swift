import AppKit

/// 把状态栏所有可选组件绘制成一张固定宽度的图。
/// 数值变化只重绘内容，不改变图片尺寸，因此菜单栏宽度不会跳动。
enum StatusBarRenderer {

    enum Layout {
        static let height: CGFloat = 18
        static let padding: CGFloat = 5
        static let gap: CGFloat = 5
        static let groupGap: CGFloat = 8

        static let cpuText: CGFloat = 46
        static let cpuSparkline: CGFloat = 34
        static let cpuCores: CGFloat = 44
        static let memoryText: CGFloat = 48
        static let memorySparkline: CGFloat = 34
        static let network: CGFloat = 58
        static let fallback: CGFloat = 24
    }

    private enum Segment {
        case cpuText
        case cpuSparkline
        case cpuCores
        case memoryText
        case memorySparkline
        case network

        var width: CGFloat {
            switch self {
            case .cpuText: return Layout.cpuText
            case .cpuSparkline: return Layout.cpuSparkline
            case .cpuCores: return Layout.cpuCores
            case .memoryText: return Layout.memoryText
            case .memorySparkline: return Layout.memorySparkline
            case .network: return Layout.network
            }
        }

        var group: Int {
            switch self {
            case .cpuText, .cpuSparkline, .cpuCores: return 0
            case .memoryText, .memorySparkline: return 1
            case .network: return 2
            }
        }
    }

    private static func segments(for components: StatusComponents) -> [Segment] {
        var result: [Segment] = []
        if components.cpuText { result.append(.cpuText) }
        if components.cpuSparkline { result.append(.cpuSparkline) }
        if components.cpuCores { result.append(.cpuCores) }
        if components.memoryText { result.append(.memoryText) }
        if components.memorySparkline { result.append(.memorySparkline) }
        if components.network { result.append(.network) }
        return result
    }

    static func width(for components: StatusComponents) -> CGFloat {
        let items = segments(for: components)
        guard !items.isEmpty else { return Layout.fallback }

        var width = Layout.padding * 2
        for (index, item) in items.enumerated() {
            if index > 0 {
                width += items[index - 1].group == item.group ? Layout.gap : Layout.groupGap
            }
            width += item.width
        }
        return ceil(width)
    }

    static func image(
        components: StatusComponents,
        snapshot: Snapshot?,
        cpuHistory: [Double],
        memoryHistory: [Double],
        ink: NSColor = .black,
        template: Bool = true
    ) -> NSImage {
        let width = width(for: components)
        let size = NSSize(width: width, height: Layout.height)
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
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            let image = NSImage(size: size)
            image.isTemplate = template
            return image
        }

        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: scale, y: scale)

        draw(
            components: components,
            snapshot: snapshot,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory,
            ink: ink,
            in: NSRect(origin: .zero, size: size)
        )

        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        image.isTemplate = template
        return image
    }

    // MARK: - 绘制

    private static func draw(
        components: StatusComponents,
        snapshot: Snapshot?,
        cpuHistory: [Double],
        memoryHistory: [Double],
        ink: NSColor,
        in bounds: NSRect
    ) {
        let items = segments(for: components)
        guard !items.isEmpty else {
            drawFallback(ink: ink, in: bounds)
            return
        }

        var x = Layout.padding
        for (index, item) in items.enumerated() {
            if index > 0 {
                x += items[index - 1].group == item.group ? Layout.gap : Layout.groupGap
            }
            let rect = NSRect(x: x, y: 0, width: item.width, height: bounds.height)
            switch item {
            case .cpuText:
                drawMetric(
                    label: "CPU",
                    value: snapshot.map { Fmt.percent($0.cpu) } ?? "—",
                    in: rect,
                    ink: ink
                )
            case .cpuSparkline:
                drawSparkline(values: cpuHistory, in: rect.insetBy(dx: 0, dy: 2), ink: ink)
            case .cpuCores:
                drawCoreBars(values: snapshot?.perCore ?? [], in: rect.insetBy(dx: 0, dy: 2.5), ink: ink)
            case .memoryText:
                drawMetric(
                    label: "MEM",
                    value: snapshot.map { Fmt.percent($0.memory.pressure) } ?? "—",
                    in: rect,
                    ink: ink
                )
            case .memorySparkline:
                drawSparkline(values: memoryHistory, in: rect.insetBy(dx: 0, dy: 2), ink: ink)
            case .network:
                drawNetwork(snapshot?.network, in: rect, ink: ink)
            }
            x += item.width
        }
    }

    private static func drawMetric(label: String, value: String, in rect: NSRect, ink: NSColor) {
        let labelFont = NSFont.systemFont(ofSize: 6.5, weight: .semibold)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: labelFont,
            .foregroundColor: ink.withAlphaComponent(0.62),
        ]
        let valueAttributes: [NSAttributedString.Key: Any] = [
            .font: valueFont,
            .foregroundColor: ink.withAlphaComponent(0.96),
        ]

        let labelString = label as NSString
        let valueString = value as NSString
        let labelSize = labelString.size(withAttributes: labelAttributes)
        let valueSize = valueString.size(withAttributes: valueAttributes)

        labelString.draw(
            at: NSPoint(x: rect.minX, y: rect.midY - labelSize.height / 2),
            withAttributes: labelAttributes
        )
        valueString.draw(
            at: NSPoint(x: rect.maxX - valueSize.width, y: rect.midY - valueSize.height / 2),
            withAttributes: valueAttributes
        )
    }

    private static func drawSparkline(values: [Double], in rect: NSRect, ink: NSColor) {
        let baseline = NSBezierPath()
        baseline.move(to: NSPoint(x: rect.minX, y: rect.minY + 0.5))
        baseline.line(to: NSPoint(x: rect.maxX, y: rect.minY + 0.5))
        baseline.lineWidth = 1
        ink.withAlphaComponent(0.13).setStroke()
        baseline.stroke()

        let samples = Array(values.suffix(30))
        guard samples.count >= 2 else {
            let flat = NSBezierPath()
            flat.move(to: NSPoint(x: rect.minX, y: rect.minY + 1))
            flat.line(to: NSPoint(x: rect.maxX, y: rect.minY + 1))
            flat.lineWidth = 1
            ink.withAlphaComponent(0.35).setStroke()
            flat.stroke()
            return
        }

        // 以当前窗口峰值自适应，低负载时也能看出“波动”
        let peak = max(samples.max() ?? 0, 0.03)
        let scale = min(1.0, max(0.08, peak * 1.25))
        let step = rect.width / CGFloat(samples.count - 1)

        var points: [NSPoint] = []
        points.reserveCapacity(samples.count)
        for (index, value) in samples.enumerated() {
            let x = rect.minX + CGFloat(index) * step
            let normalized = min(1, max(0, value / scale))
            let y = rect.minY + rect.height * CGFloat(normalized)
            points.append(NSPoint(x: x, y: y))
        }

        let area = NSBezierPath()
        area.move(to: NSPoint(x: points[0].x, y: rect.minY))
        for point in points { area.line(to: point) }
        area.line(to: NSPoint(x: points[points.count - 1].x, y: rect.minY))
        area.close()
        ink.withAlphaComponent(0.16).setFill()
        area.fill()

        let line = NSBezierPath()
        line.move(to: points[0])
        for point in points.dropFirst() { line.line(to: point) }
        line.lineWidth = 1.2
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        ink.withAlphaComponent(0.94).setStroke()
        line.stroke()
    }

    private static func drawCoreBars(values: [Double], in rect: NSRect, ink: NSColor) {
        guard !values.isEmpty else {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: rect.minX, y: rect.minY + 0.5))
            line.line(to: NSPoint(x: rect.maxX, y: rect.minY + 0.5))
            line.lineWidth = 1
            ink.withAlphaComponent(0.13).setStroke()
            line.stroke()
            return
        }

        let count = CGFloat(values.count)
        let gap: CGFloat = values.count > 20 ? 0.8 : 1.0
        let width = max(0.9, (rect.width - gap * (count - 1)) / count)
        let radius = min(1.2, width / 2)

        for (index, value) in values.enumerated() {
            let clamped = min(1, max(0, value))
            let x = rect.minX + CGFloat(index) * (width + gap)
            let track = NSRect(x: x, y: rect.minY, width: width, height: rect.height)
            ink.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()

            let height = max(1.2, rect.height * CGFloat(clamped))
            let fill = NSRect(x: x, y: rect.minY, width: width, height: height)
            ink.withAlphaComponent(0.34 + 0.62 * CGFloat(clamped)).setFill()
            NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
        }
    }

    private static func drawNetwork(_ stats: NetworkStats?, in rect: NSRect, ink: NSColor) {
        let up = stats.map { Fmt.compactRate($0.up) } ?? "—"
        let down = stats.map { Fmt.compactRate($0.down) } ?? "—"
        drawNetworkRow(arrow: "↑", value: up, centerY: rect.maxY - 4.6, rect: rect, ink: ink, alpha: 0.82)
        drawNetworkRow(arrow: "↓", value: down, centerY: rect.minY + 4.6, rect: rect, ink: ink, alpha: 0.96)
    }

    private static func drawNetworkRow(
        arrow: String,
        value: String,
        centerY: CGFloat,
        rect: NSRect,
        ink: NSColor,
        alpha: CGFloat
    ) {
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 7, weight: .medium)
        let arrowFont = NSFont.systemFont(ofSize: 7, weight: .semibold)
        let valueAttributes: [NSAttributedString.Key: Any] = [
            .font: valueFont,
            .foregroundColor: ink.withAlphaComponent(alpha),
        ]
        let arrowAttributes: [NSAttributedString.Key: Any] = [
            .font: arrowFont,
            .foregroundColor: ink.withAlphaComponent(0.58),
        ]

        let arrowSize = (arrow as NSString).size(withAttributes: arrowAttributes)
        let valueSize = (value as NSString).size(withAttributes: valueAttributes)

        (arrow as NSString).draw(
            at: NSPoint(x: rect.minX, y: centerY - arrowSize.height / 2),
            withAttributes: arrowAttributes
        )
        (value as NSString).draw(
            at: NSPoint(x: rect.minX + 8, y: centerY - valueSize.height / 2),
            withAttributes: valueAttributes
        )
    }

    private static func drawFallback(ink: NSColor, in bounds: NSRect) {
        let heights: [CGFloat] = [6, 11, 8]
        let barWidth: CGFloat = 2.4
        let gap: CGFloat = 2.2
        let totalWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
        var x = bounds.midX - totalWidth / 2

        for height in heights {
            let rect = NSRect(x: x, y: bounds.midY - height / 2, width: barWidth, height: height)
            ink.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
            x += barWidth + gap
        }
    }
}
