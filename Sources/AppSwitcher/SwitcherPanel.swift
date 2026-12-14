import AppKit

/// Row of apps with the selected app's name underneath, centered on the screen with the pointer. Each app is its icon,
/// or with previews on, a snapshot of its front window badged with its icon, the selected one sized apart from the rest.
final class SwitcherPanel: NSPanel {
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    private static let margin: CGFloat = 16
    private static let labelHeight: CGFloat = 30
    private static let pillHeight: CGFloat = 24
    private static let pillPadding: CGFloat = 12
    /// Icon size of the built-in ⌘⇥ switcher. Icons never get smaller; apps wrap onto another row instead.
    private static let standardIconSize: CGFloat = 128
    private static let iconInset: CGFloat = 10
    private static let cornerRadius: CGFloat = 20
    /// Snapshot size of the selected app; the others are `previewScale` of it. Set from the menu-bar menu.
    static var previewSize = CGSize(width: 320, height: 200)
    static var previewScale: CGFloat = 0.6
    /// Most apps per row; 0 for as many as fit. Set from the menu-bar menu.
    static var appsPerRow = 0
    /// Largest share of the row the selected app's preview takes.
    private static let maxSelectedShare: CGFloat = 0.5

    /// Holds the items and the label, inside the glass (or, before macOS 26, the HUD material).
    private let container = NSView()
    private let label = NSTextField(labelWithString: "")
    private let labelPill = PillView()
    private var items: [ItemView] = []
    private var names: [String] = []
    private var hasWindows: [Bool] = []
    private var previewWindows: [CGWindowID?] = []
    /// Cell sizes in preview mode: the selected app's and the others'.
    private var largeCell = NSSize.zero
    private var smallCell = NSSize.zero
    private var showsPreviews = false
    /// Apps per row in the current layout.
    private(set) var columns = 1
    private var rows = 1

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        container.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = Self.cornerRadius
            glass.contentView = container
            contentView = glass
        } else {
            let background = NSVisualEffectView()
            background.material = .hudWindow
            background.blendingMode = .behindWindow
            background.state = .active
            background.maskImage = Self.roundedMask(radius: Self.cornerRadius)
            container.frame = background.bounds
            background.addSubview(container)
            contentView = background
        }

        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        container.addSubview(labelPill)
        container.addSubview(label)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// With `snapshots` (keyed by window), entries are shown as previews; entries without a snapshot yet show their icon.
    func show(entries: [SwitcherEntry], selected: Int, snapshots: [CGWindowID: CGImage]? = nil) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let m = Self.margin
        let available = visible.width * 0.9 - 2 * m
        showsPreviews = snapshots != nil
        let inset = 2 * Self.iconInset
        let perRowLimit = Self.appsPerRow > 0 ? Self.appsPerRow : Int.max

        // Apps wrap onto more rows past the set number per row, or once the row is full.
        if showsPreviews {
            // The selected app has its set size, up to half the row, and the others are always `previewScale` of it.
            // When they do not fit in 90% of the screen at that size, all of them get smaller together.
            // Exactly one row holds the selected app, so the panel size does not change with it.
            let aspect = Self.previewSize.height / Self.previewSize.width
            let scale = Self.previewScale
            let availableHeight = visible.height * 0.9 - 2 * m - Self.labelHeight
            let maxWidth = min(Self.previewSize.width, available * Self.maxSelectedShare - inset)
            // Largest width of the selected preview that fits with `columns` apps per row.
            func fittingWidth(columns: Int) -> CGFloat {
                let perRow = CGFloat(columns)
                let rowCount = CGFloat((entries.count + columns - 1) / columns)
                let byWidth = (available - perRow * inset) / (1 + (perRow - 1) * scale)
                let byHeight = (availableHeight - rowCount * inset) / (aspect * (1 + (rowCount - 1) * scale))
                return min(maxWidth, byWidth, byHeight)
            }
            // The largest size; of those, the most apps per row.
            columns = (1...max(1, min(entries.count, perRowLimit))).max {
                (fittingWidth(columns: $0), $0) < (fittingWidth(columns: $1), $1)
            } ?? 1
            let largeWidth = fittingWidth(columns: columns)
            let smallWidth = largeWidth * scale
            largeCell = NSSize(width: largeWidth + inset, height: largeWidth * aspect + inset)
            smallCell = NSSize(width: smallWidth + inset, height: smallWidth * aspect + inset)
        } else {
            let fitting = max(1, Int(available / (Self.standardIconSize + inset)))
            columns = max(1, min(entries.count, perRowLimit, fitting))
            let iconSize = Self.standardIconSize
            largeCell = NSSize(width: iconSize + inset, height: iconSize + inset)
            smallCell = largeCell
        }
        rows = (entries.count + columns - 1) / columns
        let size = NSSize(width: 2 * m + largeCell.width + CGFloat(columns - 1) * smallCell.width,
                          height: 2 * m + Self.labelHeight + largeCell.height + CGFloat(rows - 1) * smallCell.height)

        items.forEach { $0.removeFromSuperview() }
        items = entries.enumerated().map { index, entry in
            let status: ItemView.Status? = !entry.hasWindows ? .noWindows
                : entry.app.isHidden ? .hidden
                : entry.window?.isMinimized == true ? .minimized : nil
            let item = ItemView(icon: entry.app.icon, status: status, inset: Self.iconInset, index: index,
                                showsPreview: showsPreviews)
            item.snapshot = entry.previewWindow.flatMap { snapshots?[$0] }
            item.onHover = { [weak self] in self?.onHover?($0) }
            item.onClick = { [weak self] in self?.onClick?($0) }
            container.addSubview(item, positioned: .below, relativeTo: labelPill)
            return item
        }
        names = entries.map(\.name)
        hasWindows = entries.map(\.hasWindows)
        previewWindows = entries.map(\.previewWindow)

        setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                        width: size.width, height: size.height), display: false)
        select(selected)
        orderFrontRegardless()
    }

    func setSnapshot(_ image: CGImage, forWindow id: CGWindowID) {
        guard showsPreviews else { return }
        for (item, window) in zip(items, previewWindows) where window == id {
            item.snapshot = image
        }
    }

    func select(_ index: Int) {
        let m = Self.margin
        let selectedRow = index / columns
        var rowTop = frame.height - m
        for row in 0..<rows {
            let range = row * columns..<min(items.count, (row + 1) * columns)
            let rowHeight = row == selectedRow ? largeCell.height : smallCell.height
            let rowWidth = range.reduce(CGFloat(0)) { $0 + ($1 == index ? largeCell.width : smallCell.width) }
            // Rows are centered; within a row, cells share a center line, so the selected one grows up and down.
            var x = (frame.width - rowWidth) / 2
            for i in range {
                let cell = i == index ? largeCell : smallCell
                items[i].isSelected = i == index
                items[i].frame = NSRect(x: x, y: rowTop - rowHeight + (rowHeight - cell.height) / 2,
                                        width: cell.width, height: cell.height)
                x += cell.width
            }
            rowTop -= rowHeight
        }
        guard items.indices.contains(index) else { return }
        label.stringValue = hasWindows[index] ? names[index] : "\(names[index]) – New Window"
        label.textColor = hasWindows[index] ? .labelColor : .secondaryLabelColor
        label.sizeToFit()
        // The name sits in a pill under the selected app, kept inside the panel.
        let pillWidth = min(label.frame.width + 2 * Self.pillPadding, frame.width - 2 * m)
        let pillX = min(max(items[index].frame.midX - pillWidth / 2, m), frame.width - m - pillWidth)
        let pillY = m + (Self.labelHeight - Self.pillHeight) / 2
        labelPill.frame = NSRect(x: pillX, y: pillY, width: pillWidth, height: Self.pillHeight)
        label.frame = NSRect(x: pillX + Self.pillPadding, y: pillY + (Self.pillHeight - label.frame.height) / 2,
                             width: pillWidth - 2 * Self.pillPadding, height: label.frame.height)
    }

    static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Capsule behind the selected app's name.
private final class PillView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        path.fill()
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

private final class ItemView: NSView {
    /// Shown as a badge on the icon or snapshot.
    enum Status {
        /// Listed without windows: switching opens a new one.
        case noWindows
        /// The app is hidden (⌘H).
        case hidden
        /// The window this entry stands for is minimized.
        case minimized

        var symbol: String {
            switch self {
            case .noWindows: "plus"
            case .hidden: "eye.slash.fill"
            case .minimized: "minus"
            }
        }
    }

    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var isSelected = false {
        didSet { if isSelected != oldValue { needsDisplay = true } }
    }
    var snapshot: CGImage? {
        didSet { needsDisplay = true }
    }

    private static let badgeFraction: CGFloat = 0.3
    private static let maxBadgeSize: CGFloat = 48
    private static let statusFraction: CGFloat = 0.2
    private static let maxStatusSize: CGFloat = 26
    private static let cornerRadius: CGFloat = 14
    /// The selected app's icon grows by this much and rises, with its shadow spreading.
    private static let liftScale: CGFloat = 1.06

    private let icon: NSImage?
    private let status: Status?
    private let inset: CGFloat
    private let index: Int
    private let showsPreview: Bool

    private var dimmed: Bool { status == .noWindows }

    init(icon: NSImage?, status: Status?, inset: CGFloat, index: Int, showsPreview: Bool) {
        self.icon = icon
        self.status = status
        self.inset = inset
        self.index = index
        self.showsPreview = showsPreview
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected {
            drawSelection()
        } else if dimmed {
            // Apps without windows: an empty, dashed slot.
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
            path.lineWidth = 1
            path.setLineDash([4, 4], count: 2, phase: 0)
            path.lineCapStyle = .round
            NSColor.secondaryLabelColor.withAlphaComponent(0.3).setStroke()
            path.stroke()
        }
        let content = bounds.insetBy(dx: inset, dy: inset)
        guard showsPreview, let snapshot else {
            // Icon mode, or no snapshot (yet): the icon at full height, centered.
            let side = min(content.width, content.height)
            let iconRect = NSRect(x: content.midX - side / 2, y: content.midY - side / 2, width: side, height: side)
            drawIcon(in: isSelected ? lifted(iconRect) : iconRect, raised: isSelected)
            // On the icon's top-right corner, inside the slot's edge.
            drawStatus(at: NSPoint(x: iconRect.maxX - side * 0.14, y: iconRect.maxY - side * 0.14), scale: side)
            return
        }
        let fit = min(content.width / CGFloat(snapshot.width), content.height / CGFloat(snapshot.height))
        let imageSize = NSSize(width: CGFloat(snapshot.width) * fit, height: CGFloat(snapshot.height) * fit)
        let imageRect = NSRect(x: content.midX - imageSize.width / 2, y: content.midY - imageSize.height / 2,
                               width: imageSize.width, height: imageSize.height)
        let imagePath = NSBezierPath(roundedRect: imageRect, xRadius: 8, yRadius: 8)
        // A soft shadow under the snapshot, deeper when selected.
        NSGraphicsContext.saveGraphicsState()
        shadow(raised: isSelected).set()
        NSColor.black.setFill()
        imagePath.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        imagePath.addClip()
        NSImage(cgImage: snapshot, size: imageSize).draw(in: imageRect, from: .zero, operation: .sourceOver,
                                                         fraction: dimmed ? 0.5 : 1)
        NSGraphicsContext.restoreGraphicsState()
        // Hairline edge.
        imagePath.lineWidth = 0.5
        NSColor.white.withAlphaComponent(0.2).setStroke()
        imagePath.stroke()
        // The app's icon over the snapshot's bottom-left corner.
        let badge = min(Self.maxBadgeSize, content.height * Self.badgeFraction)
        let badgeRect = NSRect(x: imageRect.minX - badge * 0.2, y: imageRect.minY - badge * 0.2, width: badge, height: badge)
        drawIcon(in: badgeRect, raised: false, fraction: 1)
        drawStatus(at: NSPoint(x: imageRect.maxX - 4, y: imageRect.maxY - 4), scale: imageRect.height)
    }

    /// A darker (in dark mode, lighter) shade of the panel's background, lit from the top, with a hairline edge.
    private func drawSelection() {
        let rect = bounds.insetBy(dx: 3, dy: 3)
        let path = NSBezierPath(roundedRect: rect, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
        NSGradient(starting: NSColor.labelColor.withAlphaComponent(0.2),
                   ending: NSColor.labelColor.withAlphaComponent(0.11))?.draw(in: path, angle: -90)
        let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.cornerRadius - 0.5,
                                yRadius: Self.cornerRadius - 0.5)
        edge.lineWidth = 1
        NSColor.labelColor.withAlphaComponent(0.1).setStroke()
        edge.stroke()
    }

    private func drawIcon(in rect: NSRect, raised: Bool, fraction: CGFloat? = nil) {
        NSGraphicsContext.saveGraphicsState()
        shadow(raised: raised).set()
        icon?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: fraction ?? (dimmed ? 0.4 : 1))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Dark circle with the status symbol, centered at `center`, sized from `scale`.
    private func drawStatus(at center: NSPoint, scale: CGFloat) {
        guard let status else { return }
        let side = min(Self.maxStatusSize, scale * Self.statusFraction)
        let rect = NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        let circle = NSBezierPath(ovalIn: rect)
        NSGraphicsContext.saveGraphicsState()
        shadow(raised: false).set()
        NSColor.black.withAlphaComponent(0.65).setFill()
        circle.fill()
        NSGraphicsContext.restoreGraphicsState()
        circle.lineWidth = 1
        NSColor.white.withAlphaComponent(0.85).setStroke()
        circle.stroke()
        let config = NSImage.SymbolConfiguration(pointSize: side * 0.5, weight: .bold)
            .applying(.init(hierarchicalColor: .white))
        guard let symbol = NSImage(systemSymbolName: status.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        let size = symbol.size
        symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
    }

    private func lifted(_ rect: NSRect) -> NSRect {
        let grow = rect.width * (Self.liftScale - 1) / 2
        return rect.insetBy(dx: -grow, dy: -grow).offsetBy(dx: 0, dy: 2)
    }

    private func shadow(raised: Bool) -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(raised ? 0.35 : 0.22)
        shadow.shadowBlurRadius = raised ? 8 : 4
        shadow.shadowOffset = NSSize(width: 0, height: raised ? -4 : -1.5)
        return shadow
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // Selection follows the pointer only once it moves, so a pointer resting where the panel appears changes nothing.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { onHover?(index) }
    override func mouseDown(with event: NSEvent) { onClick?(index) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
