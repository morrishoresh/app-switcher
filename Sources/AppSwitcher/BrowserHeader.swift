import AppKit

/// Top of the app and window list: a close button on the left, the strip that moves the panel with a grabber in the
/// middle, and, once the panel was moved, a button on the right that puts it back in the middle of the screen.
final class BrowserHeader: NSView {
    var onClose: (() -> Void)?
    var onResetPosition: (() -> Void)?
    /// Called when a drag of the move strip ends after moving the panel.
    var onMoveEnd: (() -> Void)?
    var showsReset = false {
        didSet {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                resetButton.animator().alphaValue = showsReset ? 1 : 0
            }
            resetButton.isEnabled = showsReset
        }
    }

    private static let buttonSize: CGFloat = 14
    private static let buttonInset: CGFloat = 10

    private let closeButton = CircleButton(symbol: "xmark", pointSize: 7, weight: .heavy, isClose: true)
    private let resetButton = CircleButton(symbol: "arrow.counterclockwise", pointSize: 8, weight: .bold, isClose: false)
    private let handle = MoveStrip()

    override init(frame: NSRect) {
        super.init(frame: frame)
        closeButton.toolTip = "Close (Esc)"
        closeButton.onClick = { [weak self] in self?.onClose?() }
        resetButton.toolTip = "Reset Position"
        resetButton.onClick = { [weak self] in self?.onResetPosition?() }
        resetButton.alphaValue = 0
        resetButton.isEnabled = false
        handle.toolTip = "Drag to move"
        handle.onMoveEnd = { [weak self] in self?.onMoveEnd?() }
        [handle, closeButton, resetButton].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let size = Self.buttonSize, inset = Self.buttonInset
        let side = size + 2 * inset
        closeButton.frame = NSRect(x: inset, y: (bounds.height - size) / 2, width: size, height: size)
        resetButton.frame = NSRect(x: bounds.width - inset - size, y: (bounds.height - size) / 2, width: size, height: size)
        handle.frame = NSRect(x: side, y: 0, width: bounds.width - 2 * side, height: bounds.height)
    }
}

/// Small round button: gray, with a red fill and white symbol under the pointer for close, a darker gray otherwise.
private final class CircleButton: NSView {
    var onClick: (() -> Void)?
    var isEnabled = true

    private let isClose: Bool
    private let image: NSImage?
    private var isHovered = false { didSet { needsDisplay = true } }

    init(symbol: String, pointSize: CGFloat, weight: NSFont.Weight, isClose: Bool) {
        self.isClose = isClose
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let hovered = isHovered && isEnabled
        let fill: NSColor = isClose && hovered ? .systemRed : NSColor.labelColor.withAlphaComponent(hovered ? 0.2 : 0.12)
        fill.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        if isClose && hovered {
            NSColor.black.withAlphaComponent(0.15).setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.25, dy: 0.25))
            ring.lineWidth = 0.5
            ring.stroke()
        }
        guard let image else { return }
        let tint: NSColor = isClose ? (hovered ? .white : .secondaryLabelColor) : (hovered ? .labelColor : .secondaryLabelColor)
        let tinted = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: NSRect(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2,
                               width: image.size.width, height: image.size.height))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }
}

/// Strip that moves the panel when dragged, with a grabber in the middle that widens under the pointer and takes the
/// accent color while dragging. Tracks the drag itself, so it knows when the drag ends.
private final class MoveStrip: NSView {
    var onMoveEnd: (() -> Void)?

    private let grabber = CALayer()
    private var isHovered = false { didSet { updateGrabber() } }
    private var isDragging = false { didSet { updateGrabber() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        grabber.cornerRadius = 2.5
        grabber.borderWidth = 0.5
        grabber.shadowOpacity = 0.15
        grabber.shadowRadius = 0.5
        grabber.shadowOffset = CGSize(width: 0, height: -0.5)
        layer?.addSublayer(grabber)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateGrabber(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateGrabber(animated: false)
    }

    private func updateGrabber(animated: Bool = true) {
        let active = isHovered || isDragging
        let width: CGFloat = active ? 52 : 38
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        grabber.frame = NSRect(x: bounds.midX - width / 2, y: bounds.midY - 2.5, width: width, height: 5)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            grabber.backgroundColor = (isDragging ? NSColor.controlAccentColor
                                       : NSColor.secondaryLabelColor.withAlphaComponent(active ? 0.75 : 0.45)).cgColor
            grabber.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        }
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        guard let panel = window else { return }
        isDragging = true
        defer { isDragging = false }
        let start = NSEvent.mouseLocation, origin = panel.frame.origin
        var moved = false
        while let next = panel.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type == .leftMouseDragged {
            let now = NSEvent.mouseLocation
            panel.setFrameOrigin(NSPoint(x: origin.x + now.x - start.x, y: origin.y + now.y - start.y))
            moved = true
        }
        if moved { onMoveEnd?() }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}
