import AppKit

/// 把状态栏所有可选组件绘制成一张固定宽度的图。
/// 数值变化只重绘内容，不改变图片尺寸，因此菜单栏宽度不会跳动。
enum StatusBarRenderer {

    enum Layout {
        static let height: CGFloat = 24
        static let padding: CGFloat = 4
        static let gap: CGFloat = 7

        static let cpuText: CGFloat = 54
        static let cpuSparkline: CGFloat = 40
        static let cpuCores: CGFloat = 48
        static let memoryText: CGFloat = 56
        static let memorySparkline: CGFloat = 40
        static let network: CGFloat = 50
        static let fallback: CGFloat = 28
    }

    private static func width(of kind: StatusComponentKind) -> CGFloat {
        switch kind {
        case .cpuText: return Layout.cpuText
        case .cpuSparkline: return Layout.cpuSparkline
        case .cpuCores: return Layout.cpuCores
        case .memoryText: return Layout.memoryText
        case .memorySparkline: return Layout.memorySparkline
        case .network: return Layout.network
        }
    }

    static func width(for components: StatusComponents) -> CGFloat {
        let order = components.order
        guard !order.isEmpty else { return Layout.fallback }

        var total = Layout.padding * 2
        for (index, kind) in order.enumerated() {
            if index > 0 { total += Layout.gap }
            total += width(of: kind)
        }
        return ceil(total)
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
        let order = components.order
        guard !order.isEmpty else {
            drawFallback(ink: ink, in: bounds)
            return
        }

        var x = Layout.padding
        for (index, kind) in order.enumerated() {
            if index > 0 { x += Layout.gap }
            let itemWidth = width(of: kind)
            let rect = NSRect(x: x, y: 0, width: itemWidth, height: bounds.height)
            switch kind {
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
                    value: snapshot.map { Fmt.percent($0.memory.usage) } ?? "—",
                    in: rect,
                    ink: ink
                )
            case .memorySparkline:
                // 内存使用率用固定 0–100% 比例，曲线高度和文字数值一致
                drawSparkline(values: memoryHistory, in: rect.insetBy(dx: 0, dy: 2), ink: ink, fixedMax: 1.0)
            case .network:
                drawNetwork(snapshot?.network, in: rect, ink: ink)
            }
            x += itemWidth
        }
    }

    private static func drawMetric(label: String, value: String, in rect: NSRect, ink: NSColor) {
        let labelFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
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

    private static func drawSparkline(
        values: [Double],
        in rect: NSRect,
        ink: NSColor,
        fixedMax: Double? = nil
    ) {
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

        // CPU 折线按当前窗口峰值自适应；内存使用率由调用方指定固定 0–100% 比例
        let scale: Double
        if let fixedMax {
            scale = max(0.01, fixedMax)
        } else {
            let peak = max(samples.max() ?? 0, 0.03)
            scale = min(1.0, max(0.08, peak * 1.25))
        }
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
        line.lineWidth = 1.35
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
        drawNetworkRow(arrowUp: true, value: up, centerY: rect.maxY - 6.2, rect: rect, ink: ink, alpha: 0.82)
        drawNetworkRow(arrowUp: false, value: down, centerY: rect.minY + 6.2, rect: rect, ink: ink, alpha: 0.96)
    }

    private static func drawNetworkRow(
        arrowUp: Bool,
        value: String,
        centerY: CGFloat,
        rect: NSRect,
        ink: NSColor,
        alpha: CGFloat
    ) {
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        let valueAttributes: [NSAttributedString.Key: Any] = [
            .font: valueFont,
            .foregroundColor: ink.withAlphaComponent(alpha),
        ]

        // 自绘粗箭头，比 Unicode ↑/↓ 在小尺寸下更清楚
        let arrowColor = ink.withAlphaComponent(0.92)
        let arrowX = rect.minX + 3.5
        let halfHeight: CGFloat = 4.2
        let stemTop = arrowUp ? centerY + halfHeight - 1 : centerY + halfHeight
        let stemBottom = arrowUp ? centerY - halfHeight : centerY - halfHeight + 1

        let stem = NSBezierPath()
        stem.move(to: NSPoint(x: arrowX, y: stemBottom))
        stem.line(to: NSPoint(x: arrowX, y: stemTop))
        stem.lineWidth = 1.8
        stem.lineCapStyle = .round
        arrowColor.setStroke()
        stem.stroke()

        let head = NSBezierPath()
        if arrowUp {
            head.move(to: NSPoint(x: arrowX, y: centerY + halfHeight))
            head.line(to: NSPoint(x: arrowX - 3, y: centerY + halfHeight - 4))
            head.line(to: NSPoint(x: arrowX + 3, y: centerY + halfHeight - 4))
        } else {
            head.move(to: NSPoint(x: arrowX, y: centerY - halfHeight))
            head.line(to: NSPoint(x: arrowX - 3, y: centerY - halfHeight + 4))
            head.line(to: NSPoint(x: arrowX + 3, y: centerY - halfHeight + 4))
        }
        head.close()
        arrowColor.setFill()
        head.fill()

        let valueSize = (value as NSString).size(withAttributes: valueAttributes)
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
