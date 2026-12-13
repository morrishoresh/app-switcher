import AppKit

// Control Center style controls hosted in menu item views, as in NightOwl. Clicking them does not close the menu.

/// Shared layout of the menu's custom views.
enum MenuLayout {
    static let width: CGFloat = 330
    /// Horizontal margin of cards and rows inside the menu, matching the status card.
    static let inset: CGFloat = 6
    static let padding: CGFloat = 10

    /// A menu item hosting `view`; the view stretches to the menu's width.
    static func item(_ view: NSView) -> NSMenuItem {
        view.autoresizingMask = [.width]
        let item = NSMenuItem()
        item.view = view
        return item
    }
}

/// A custom-drawn clickable control: tracks hover and press, and calls `onClick` on release inside.
class MenuButton: NSView {
    var onClick: (() -> Void)?
    var isEnabled = true {
        didSet { alphaValue = isEnabled ? 1 : 0.45; needsDisplay = true }
    }
    private(set) var isHovered = false
    private(set) var isPressed = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; isPressed = false; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let fire = isPressed && bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        needsDisplay = true
        if fire { onClick?() }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onClick?()
        return true
    }

    /// Translucent fill that reads on both light and dark menus.
    static func fill(_ alpha: CGFloat) -> NSColor { NSColor.labelColor.withAlphaComponent(alpha) }

    static func symbol(_ name: String, size: CGFloat, color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }

    static func drawCentered(_ image: NSImage, in rect: NSRect) {
        let size = image.size
        image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    static func draw(_ text: String, font: NSFont, color: NSColor, in rect: NSRect,
                     alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = alignment
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color,
                                                                   .paragraphStyle: style])
        let height = string.boundingRect(with: rect.size, options: .usesLineFragmentOrigin).height
        string.draw(with: NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
    }
}

/// A switch row: round icon button (filled in `color` when on), title and status line.
final class ToggleRow: MenuButton {
    static let height: CGFloat = 42

    let symbol: String
    let color: NSColor
    let title: String
    var subtitle: String
    var isOn: Bool

    init(symbol: String, color: NSColor, title: String, subtitle: String, isOn: Bool) {
        self.symbol = symbol
        self.color = color
        self.title = title
        self.subtitle = subtitle
        self.isOn = isOn
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: Self.height))
        setAccessibilityLabel(title)
        setAccessibilityValue(isOn ? "on" : "off")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered && isEnabled {
            Self.fill(0.07).set()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        let circle = NSRect(x: 6, y: (bounds.height - 30) / 2, width: 30, height: 30)
        let path = NSBezierPath(ovalIn: circle)
        if isOn {
            NSGradient(starting: color.highlight(withLevel: 0.2) ?? color, ending: color)?.draw(in: path, angle: 90)
        } else {
            Self.fill(0.12).set()
            path.fill()
        }
        if isPressed {
            NSColor(white: 0, alpha: 0.18).set()
            path.fill()
        }
        if let glyph = Self.symbol(symbol, size: 13, color: isOn ? .white : .labelColor) {
            Self.drawCentered(glyph, in: circle)
        }
        let x = circle.maxX + 10
        let width = bounds.width - x - 6
        Self.draw(title, font: .systemFont(ofSize: 13, weight: .semibold), color: .labelColor,
                  in: NSRect(x: x, y: bounds.midY - 16, width: width, height: 16))
        Self.draw(subtitle, font: .systemFont(ofSize: 11), color: .secondaryLabelColor,
                  in: NSRect(x: x, y: bounds.midY + 1, width: width, height: 14))
    }
}

/// A capsule chip, filled in `color` when selected.
final class Chip: MenuButton {
    static let height: CGFloat = 22
    static let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let selectedFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    let title: String
    let color: NSColor
    let isSelected: Bool

    init(title: String, color: NSColor, isSelected: Bool, accessibilityLabel: String) {
        self.title = title
        self.color = color
        self.isSelected = isSelected
        super.init(frame: NSRect(x: 0, y: 0, width: 40, height: Self.height))
        setAccessibilityLabel(accessibilityLabel)
        setAccessibilitySelected(isSelected)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var naturalWidth: CGFloat { Self.textWidth(title, font: Self.selectedFont) + 16 }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        if isSelected {
            NSGradient(starting: color.highlight(withLevel: 0.2) ?? color, ending: color)?.draw(in: path, angle: 90)
        } else {
            Self.fill(isHovered ? 0.15 : 0.08).set()
            path.fill()
        }
        if isPressed {
            NSColor(white: 0, alpha: 0.15).set()
            path.fill()
        }
        Self.draw(title, font: isSelected ? Self.selectedFont : Self.font,
                  color: isSelected ? .white : .labelColor, in: bounds, alignment: .center)
    }
}

/// A capsule button with an optional SF Symbol, for actions that leave the menu.
final class PillButton: MenuButton {
    static let height: CGFloat = 24
    static let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    let title: String
    let symbol: String?

    init(title: String, symbol: String?) {
        self.title = title
        self.symbol = symbol
        super.init(frame: NSRect(x: 0, y: 0, width: 80, height: Self.height))
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var naturalWidth: CGFloat { Self.textWidth(title, font: Self.font) + (symbol == nil ? 22 : 40) }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        Self.fill(isPressed ? 0.2 : isHovered ? 0.14 : 0.08).set()
        path.fill()
        var textRect = bounds.insetBy(dx: 11, dy: 0)
        if let symbol, let glyph = Self.symbol(symbol, size: 11, color: .labelColor) {
            Self.drawCentered(glyph, in: NSRect(x: 9, y: 0, width: 16, height: bounds.height))
            textRect = NSRect(x: 29, y: 0, width: bounds.width - 29 - 11, height: bounds.height)
        }
        Self.draw(title, font: Self.font, color: .labelColor, in: textRect)
    }
}

/// A small switch with its label on the right.
final class SwitchButton: MenuButton {
    static let height: CGFloat = 24
    static let font = NSFont.systemFont(ofSize: 12)

    let title: String
    let isOn: Bool

    init(title: String, isOn: Bool) {
        self.title = title
        self.isOn = isOn
        super.init(frame: NSRect(x: 0, y: 0, width: 120, height: Self.height))
        setAccessibilityLabel(title)
        setAccessibilityValue(isOn ? "on" : "off")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }

    var naturalWidth: CGFloat { 26 + 8 + Self.textWidth(title, font: Self.font) }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSRect(x: 0, y: (bounds.height - 15) / 2, width: 26, height: 15)
        let trackPath = NSBezierPath(roundedRect: track, xRadius: 7.5, yRadius: 7.5)
        (isOn ? NSColor.controlAccentColor : Self.fill(isHovered ? 0.22 : 0.15)).set()
        trackPath.fill()
        let knobX = isOn ? track.maxX - 13.5 : track.minX + 1.5
        let knob = NSBezierPath(ovalIn: NSRect(x: knobX, y: track.minY + 1.5, width: 12, height: 12))
        NSShadow.withShadow { NSColor.white.set(); knob.fill() }
        Self.draw(title, font: Self.font, color: .labelColor,
                  in: NSRect(x: track.maxX + 8, y: 0, width: bounds.width - track.maxX - 8, height: bounds.height))
    }
}

private extension NSShadow {
    static func withShadow(_ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.3)
        shadow.shadowBlurRadius = 1.5
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.set()
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Small secondary section title, e.g. "Kept awake by".
final class SectionLabel: NSView {
    private let title: String

    init(_ title: String) {
        self.title = title
        super.init(frame: NSRect(x: 0, y: 0, width: MenuLayout.width, height: 22))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        MenuButton.draw(title, font: .systemFont(ofSize: 11, weight: .semibold), color: .secondaryLabelColor,
                        in: NSRect(x: MenuLayout.inset + MenuLayout.padding, y: 4,
                                   width: bounds.width - 2 * (MenuLayout.inset + MenuLayout.padding),
                                   height: bounds.height - 4))
    }
}

/// Rows of buttons: an optional switch on the left, pill buttons on the right.
final class FooterRow: NSView {
    private let toggle: SwitchButton?
    private let buttons: [PillButton]

    init(toggle: SwitchButton?, buttons: [PillButton]) {
        self.toggle = toggle
        self.buttons = buttons
        super.init(frame: NSRect(x: 0, y: 0, width: MenuLayout.width, height: PillButton.height + 12))
        ([toggle].compactMap { $0 } as [NSView] + buttons).forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let left = MenuLayout.inset + MenuLayout.padding
        toggle?.frame = NSRect(x: left, y: 6, width: toggle?.naturalWidth ?? 0, height: SwitchButton.height)
        var x = bounds.width - MenuLayout.inset - 4
        for button in buttons.reversed() {
            x -= button.naturalWidth
            button.frame = NSRect(x: x, y: 6, width: button.naturalWidth, height: PillButton.height)
            x -= 6
        }
    }
}

/// A rounded card: switch rows, then labeled sections below a divider, each a row of chips or a control.
final class Card: NSView {
    struct Section {
        let title: String
        let chips: [Chip]
        /// Shown instead of chips, e.g. a slider, at the chips' height.
        let control: NSView?
        var isEnabled = true

        init(title: String, chips: [Chip], isEnabled: Bool = true) {
            self.title = title
            self.chips = chips
            control = nil
            self.isEnabled = isEnabled
        }

        init(title: String, control: NSView) {
            self.title = title
            chips = []
            self.control = control
        }
    }

    private let rows: [ToggleRow]
    private let sections: [Section]
    private static let labelHeight: CGFloat = 16
    private static let sectionHeight: CGFloat = 5 + labelHeight + 4 + Chip.height
    private static let topMargin: CGFloat = 2

    init(rows: [ToggleRow], sections: [Section] = []) {
        self.rows = rows
        self.sections = sections
        var content = 6 + CGFloat(rows.count) * ToggleRow.height
        if !sections.isEmpty { content += 4 + CGFloat(sections.count) * Self.sectionHeight + MenuLayout.padding - 4 }
        else { content += 6 }
        super.init(frame: NSRect(x: 0, y: 0, width: MenuLayout.width, height: Self.topMargin + content + MenuLayout.inset))
        rows.forEach(addSubview)
        for section in sections {
            section.chips.forEach { chip in
                chip.isEnabled = section.isEnabled
                addSubview(chip)
            }
            if let control = section.control { addSubview(control) }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    private var card: NSRect {
        NSRect(x: MenuLayout.inset, y: Self.topMargin, width: bounds.width - 2 * MenuLayout.inset,
               height: bounds.height - Self.topMargin - MenuLayout.inset)
    }

    private var dividerY: CGFloat { card.minY + 6 + CGFloat(rows.count) * ToggleRow.height + 4 }

    private func sectionY(_ index: Int) -> CGFloat { dividerY + CGFloat(index) * Self.sectionHeight }

    override func layout() {
        super.layout()
        var y = card.minY + 6
        for row in rows {
            row.frame = NSRect(x: card.minX + 4, y: y, width: card.width - 8, height: ToggleRow.height)
            y += ToggleRow.height
        }
        let left = card.minX + MenuLayout.padding
        let width = card.width - 2 * MenuLayout.padding
        for (index, section) in sections.enumerated() {
            let controlY = sectionY(index) + 5 + Self.labelHeight + 4
            if let control = section.control {
                control.frame = NSRect(x: left, y: controlY, width: width, height: Chip.height)
                continue
            }
            // Chips share the row's width in proportion to their text.
            let chips = section.chips
            let available = width - CGFloat(max(0, chips.count - 1)) * 4
            let natural = chips.reduce(0) { $0 + $1.naturalWidth }
            let extra = max(0, available - natural) / CGFloat(max(1, chips.count))
            var x = left
            for chip in chips {
                let chipWidth = natural > available ? chip.naturalWidth * available / natural : chip.naturalWidth + extra
                chip.frame = NSRect(x: x, y: controlY, width: chipWidth, height: Chip.height)
                x += chipWidth + 4
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        MenuButton.fill(0.05).set()
        NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12).fill()
        guard !sections.isEmpty else { return }
        MenuButton.fill(0.1).set()
        NSRect(x: card.minX + MenuLayout.padding, y: dividerY, width: card.width - 2 * MenuLayout.padding, height: 1).fill()
        for (index, section) in sections.enumerated() {
            MenuButton.draw(section.title, font: .systemFont(ofSize: 11, weight: .medium),
                            color: section.isEnabled ? .secondaryLabelColor : .tertiaryLabelColor,
                            in: NSRect(x: card.minX + MenuLayout.padding, y: sectionY(index) + 5,
                                       width: card.width - 2 * MenuLayout.padding, height: Self.labelHeight))
        }
    }
}

/// Status card at the top of the menu: a small switcher on a gradient, with the status underneath the name.
final class MenuHeaderView: NSView {
    private static let height: CGFloat = 76
    private static let padding: CGFloat = 12

    private let title: String
    private let detail: String
    private let isActive: Bool

    init(title: String, detail: String, isActive: Bool) {
        self.title = title
        self.detail = detail
        self.isActive = isActive
        super.init(frame: NSRect(x: 0, y: 0, width: MenuLayout.width, height: Self.height))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(title). \(detail)")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let card = bounds.insetBy(dx: MenuLayout.inset, dy: MenuLayout.inset)
        let path = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
        let (top, bottom) = isActive
            ? (NSColor(srgbRed: 0.22, green: 0.42, blue: 0.92, alpha: 1), NSColor(srgbRed: 0.33, green: 0.20, blue: 0.68, alpha: 1))
            : (NSColor(srgbRed: 0.32, green: 0.34, blue: 0.40, alpha: 1), NSColor(srgbRed: 0.16, green: 0.17, blue: 0.21, alpha: 1))
        NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: 90)
        drawSwitcher(in: NSRect(x: card.minX + Self.padding, y: card.midY - 20, width: 64, height: 40))
        let x = card.minX + Self.padding + 64 + 14
        let width = card.maxX - Self.padding - x
        MenuButton.draw(title, font: .systemFont(ofSize: 13, weight: .semibold), color: .white,
                        in: NSRect(x: x, y: card.midY - 17, width: width, height: 17))
        MenuButton.draw(detail, font: .systemFont(ofSize: 11), color: NSColor(white: 1, alpha: 0.75),
                        in: NSRect(x: x, y: card.midY + 1, width: width, height: 15))
    }

    /// A glass panel holding three app tiles, the middle one selected.
    private func drawSwitcher(in rect: NSRect) {
        let panel = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        NSColor(white: 1, alpha: 0.18).setFill()
        panel.fill()
        NSColor(white: 1, alpha: 0.3).setStroke()
        panel.lineWidth = 0.5
        panel.stroke()
        let tile: CGFloat = 14, gap: CGFloat = 5
        let colors = [NSColor.systemOrange, .white, .systemGreen]
        var x = rect.midX - (3 * tile + 2 * gap) / 2
        for (index, color) in colors.enumerated() {
            let square = NSRect(x: x, y: rect.midY - tile / 2, width: tile, height: tile)
            if index == 1 {
                let ring = NSBezierPath(roundedRect: square.insetBy(dx: -3, dy: -3), xRadius: 5, yRadius: 5)
                NSColor(white: 1, alpha: 0.35).setFill()
                ring.fill()
            }
            (index == 1 ? NSColor.systemBlue : color).setFill()
            NSBezierPath(roundedRect: square, xRadius: 3.5, yRadius: 3.5).fill()
            if index == 1, let glyph = MenuButton.symbol("command", size: 8, color: .white) {
                MenuButton.drawCentered(glyph, in: square)
            }
            x += tile + gap
        }
    }
}
