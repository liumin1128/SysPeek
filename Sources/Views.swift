import AppKit

// MARK: - 配色

enum Palette {
    static let cpu = NSColor.systemBlue
    static let memory = NSColor.systemBlue
    static let wired = NSColor.systemPurple
    static let compressed = NSColor.systemOrange
    static let cached = NSColor.systemGray
    static let disk = NSColor.systemIndigo
    static let down = NSColor.systemGreen
    static let up = NSColor.systemOrange

    static let track = NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.08)
    }

    static let cardFill = NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor.white.withAlphaComponent(0.055) : NSColor.white.withAlphaComponent(0.82)
    }

    static let cardStroke = NSColor(name: nil) { appearance in
        appearance.isDark ? NSColor.white.withAlphaComponent(0.075) : NSColor.black.withAlphaComponent(0.055)
    }

    static func usageColor(_ fraction: Double) -> NSColor {
        if fraction >= 0.9 { return .systemRed }
        if fraction >= 0.75 { return .systemOrange }
        return cpu
    }
}

extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

// MARK: - 通用小工具

func makeLabel(
    _ text: String,
    size: CGFloat = 11,
    weight: NSFont.Weight = .regular,
    color: NSColor = .secondaryLabelColor,
    mono: Bool = false
) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = mono
        ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
        : .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.maximumNumberOfLines = 1
    field.usesSingleLineMode = true
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
}

func makeSymbol(_ name: String, size: CGFloat = 11, color: NSColor = .secondaryLabelColor, weight: NSFont.Weight = .medium) -> NSImageView {
    let view = NSImageView()
    let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    view.contentTintColor = color
    view.imageScaling = .scaleProportionallyDown
    view.translatesAutoresizingMaskIntoConstraints = false
    view.widthAnchor.constraint(equalToConstant: size + 5).isActive = true
    view.heightAnchor.constraint(equalToConstant: size + 4).isActive = true
    view.setContentHuggingPriority(.required, for: .horizontal)
    view.setContentCompressionResistancePriority(.required, for: .horizontal)
    return view
}

func hStack(_ views: [NSView], spacing: CGFloat = 6, alignment: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.alignment = alignment
    stack.spacing = spacing
    stack.distribution = .fill
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
}

func vStack(_ views: [NSView], spacing: CGFloat = 6, alignment: NSLayoutConstraint.Attribute = .width) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = alignment
    stack.spacing = spacing
    stack.distribution = .fill
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
}

func flexibleSpacer() -> NSView {
    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    return spacer
}

// MARK: - 背景

final class PanelBackgroundView: NSView {
    // macOS 26+ 交给 NSPopover 自己的系统材质；13–25 保持原来的不透明渐变。
    override var isOpaque: Bool { !AppearancePolicy.usesSystemMaterial }

    override func draw(_ dirtyRect: NSRect) {
        guard !AppearancePolicy.usesSystemMaterial else { return }
        let dark = effectiveAppearance.isDark
        let top = dark
            ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.145, alpha: 1)
            : NSColor(srgbRed: 0.975, green: 0.978, blue: 0.988, alpha: 1)
        let bottom = dark
            ? NSColor(srgbRed: 0.072, green: 0.074, blue: 0.086, alpha: 1)
            : NSColor(srgbRed: 0.925, green: 0.935, blue: 0.955, alpha: 1)
        NSGradient(starting: top, ending: bottom)?.draw(in: bounds, angle: -90)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class CardView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        Palette.cardFill.setFill()
        path.fill()
        Palette.cardStroke.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class HairlineView: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 1) }

    override func draw(_ dirtyRect: NSRect) {
        let color = effectiveAppearance.isDark
            ? NSColor.white.withAlphaComponent(0.07)
            : NSColor.black.withAlphaComponent(0.06)
        color.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

final class DotView: NSView {
    var color: NSColor = .systemGreen {
        didSet { needsDisplay = true }
    }

    init(size: CGFloat = 6, color: NSColor = .systemGreen) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
    }
}

// MARK: - 图标徽标

final class BadgeView: NSView {
    init(symbol: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 34, height: 34))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 34).isActive = true
        heightAnchor.constraint(equalToConstant: 34).isActive = true

        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        imageView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        imageView.contentTintColor = .white
        imageView.imageScaling = .scaleProportionallyDown
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 22),
            imageView.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9)
        let gradient = NSGradient(colors: [
            NSColor(srgbRed: 0.31, green: 0.55, blue: 1.0, alpha: 1),
            NSColor(srgbRed: 0.38, green: 0.32, blue: 0.95, alpha: 1),
        ])
        gradient?.draw(in: path, angle: -65)
    }
}

// MARK: - 折线图

final class SparklineView: NSView {
    var values: [Double] = [] {
        didSet { needsDisplay = true }
    }
    var color: NSColor = Palette.cpu {
        didSet { needsDisplay = true }
    }
    var maxPoints = 60
    var showsGrid = true

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 44)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = NSRect(x: 0, y: 2, width: bounds.width, height: max(1, bounds.height - 4))

        if showsGrid {
            let gridColor = effectiveAppearance.isDark
                ? NSColor.white.withAlphaComponent(0.055)
                : NSColor.black.withAlphaComponent(0.045)
            gridColor.setStroke()
            for index in 0...3 {
                let y = rect.minY + rect.height * CGFloat(index) / 3
                let line = NSBezierPath()
                line.move(to: NSPoint(x: rect.minX, y: y))
                line.line(to: NSPoint(x: rect.maxX, y: y))
                line.lineWidth = 1
                line.stroke()
            }
        }

        let slice = Array(values.suffix(maxPoints))
        guard slice.count >= 2, rect.width > 4 else {
            Palette.track.setStroke()
            let placeholder = NSBezierPath()
            placeholder.move(to: NSPoint(x: rect.minX, y: rect.minY + 0.5))
            placeholder.line(to: NSPoint(x: rect.maxX, y: rect.minY + 0.5))
            placeholder.lineWidth = 1
            placeholder.stroke()
            return
        }

        let denominator = CGFloat(max(1, maxPoints - 1))
        func point(at index: Int, value: Double) -> NSPoint {
            let x = rect.minX + rect.width * CGFloat(index) / denominator
            let y = rect.minY + rect.height * CGFloat(Fmt.clampPercent(value))
            return NSPoint(x: x, y: y)
        }

        let points = slice.enumerated().map { point(at: $0.offset, value: $0.element) }
        let lastX = points[points.count - 1].x

        let area = NSBezierPath()
        area.move(to: NSPoint(x: points[0].x, y: rect.minY))
        for p in points { area.line(to: p) }
        area.line(to: NSPoint(x: lastX, y: rect.minY))
        area.close()

        if let gradient = NSGradient(colors: [
            color.withAlphaComponent(0.32),
            color.withAlphaComponent(0.015),
        ]) {
            gradient.draw(in: area, angle: -90)
        }

        let line = NSBezierPath()
        line.move(to: points[0])
        for p in points.dropFirst() { line.line(to: p) }
        line.lineWidth = 1.7
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        color.setStroke()
        line.stroke()

        color.setFill()
        let dot = NSBezierPath(ovalIn: NSRect(
            x: points[points.count - 1].x - 2.6,
            y: points[points.count - 1].y - 2.6,
            width: 5.2,
            height: 5.2
        ))
        dot.fill()
    }
}

// MARK: - 每核柱状图

final class CoreBarsView: NSView {
    var values: [Double] = [] {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !values.isEmpty else { return }
        let gap: CGFloat = 3
        let count = CGFloat(values.count)
        let barWidth = max(2, (bounds.width - gap * (count - 1)) / count)
        let radius = min(2.5, barWidth / 2)

        for (index, value) in values.enumerated() {
            let x = CGFloat(index) * (barWidth + gap)
            let trackRect = NSRect(x: x, y: 0, width: barWidth, height: bounds.height)
            Palette.track.setFill()
            NSBezierPath(roundedRect: trackRect, xRadius: radius, yRadius: radius).fill()

            let height = max(2, bounds.height * CGFloat(Fmt.clampPercent(value)))
            let fillRect = NSRect(x: x, y: 0, width: barWidth, height: height)
            Palette.usageColor(value).withAlphaComponent(0.92).setFill()
            NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius).fill()
        }
    }
}

// MARK: - 堆叠条 / 单条

final class StackedBarView: NSView {
    struct Segment {
        var value: Double
        var color: NSColor
    }

    var segments: [Segment] = [] {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 10)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        Palette.track.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        let total = segments.reduce(0) { $0 + max(0, $1.value) }
        guard total > 0 else { return }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()

        var x = bounds.minX
        for segment in segments {
            let value = max(0, segment.value)
            guard value > 0 else { continue }
            let width = bounds.width * CGFloat(value / total)
            segment.color.setFill()
            NSRect(x: x, y: bounds.minY, width: width + 0.5, height: bounds.height).fill()
            x += width
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class MeterView: NSView {
    var value: Double = 0 {
        didSet { needsDisplay = true }
    }
    var color: NSColor = Palette.disk {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 8)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        Palette.track.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        let width = bounds.width * CGFloat(Fmt.clampPercent(value))
        guard width > 0.5 else { return }
        color.withAlphaComponent(0.9).setFill()
        NSBezierPath(
            roundedRect: NSRect(x: 0, y: 0, width: max(width, bounds.height), height: bounds.height),
            xRadius: radius,
            yRadius: radius
        ).fill()
    }
}
