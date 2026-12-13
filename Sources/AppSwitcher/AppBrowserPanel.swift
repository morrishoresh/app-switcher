import AppKit

/// Scrollable list of what the ⌘⇥ switcher lists, centered on the screen with the pointer; opened by clicking the
/// menu-bar icon or with ⌥⇥. With Each Window Separately on, the windows of an app with more than one are listed
/// under it. Typing filters the list by app name and window title. ↑ / ↓ move, Return switches, Esc clears the
/// search or, with it empty, closes, as does a click elsewhere.
final class AppBrowserPanel: NSPanel, NSSearchFieldDelegate {
    /// Called with the chosen entry, after the panel has closed.
    var onChoose: ((SwitcherEntry) -> Void)?

    private static let width: CGFloat = 520
    private static let padding: CGFloat = 8
    private static let searchHeight: CGFloat = 44
    private static let cornerRadius: CGFloat = 20
    /// Largest share of the screen's height the panel takes before it scrolls.
    private static let maxHeightShare: CGFloat = 0.7

    private let searchField = NSSearchField()
    private let scrollView = NSScrollView()
    private let list = FlippedView()
    private var entries: [SwitcherEntry] = []
    private var rows: [RowView] = []
    private var selected = -1
    /// Pointer location at the last selection by key, so rows scrolled under a still pointer do not take the selection.
    private var keyboardMouseLocation: NSPoint?
    /// Top edge and visible frame of the screen the panel opened on; it keeps its top edge while the filter changes
    /// its height.
    private var top: CGFloat = 0
    private var screenFrame = NSRect.zero
    /// When the panel last closed: a click on the menu-bar icon that closed it by taking key must not reopen it.
    private(set) var closedAt = Date.distantPast

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let container = FlippedView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 200))
        container.autoresizingMask = [.width, .height]

        searchField.placeholderString = "Search apps and windows"
        searchField.font = .systemFont(ofSize: 15)
        searchField.controlSize = .large
        searchField.focusRingType = .none
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self
        searchField.frame = NSRect(x: 2 * Self.padding, y: Self.padding + 4, width: Self.width - 4 * Self.padding, height: 28)
        searchField.autoresizingMask = [.width]
        container.addSubview(searchField)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: Self.padding, right: 0)
        scrollView.documentView = list
        scrollView.frame = NSRect(x: 0, y: Self.searchHeight, width: Self.width, height: 200 - Self.searchHeight)
        scrollView.autoresizingMask = [.width, .height]
        container.addSubview(scrollView)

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
            background.maskImage = SwitcherPanel.roundedMask(radius: Self.cornerRadius)
            container.frame = background.bounds
            background.addSubview(container)
            contentView = background
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Lists `entries` in their order, grouping each app's windows under it, and selects the one ⌘⇥ would select
    /// first: the entry after the front one.
    func show(entries: [SwitcherEntry]) {
        self.entries = entries
        searchField.stringValue = ""
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        screenFrame = screen.visibleFrame
        top = screenFrame.midY + min(contentHeight(rowsHeight: listRows(entries).reduce(0) { $0 + $1.kind.height }),
                                 screenFrame.height * Self.maxHeightShare) / 2
        reload()
        keyboardMouseLocation = mouse
        let next = entries.count > 1 ? entries[1] : entries.first
        select(rows.firstIndex { row in
            guard let entry = row.entry, let next, row.kind != .appHeader else { return false }
            return entry.app.processIdentifier == next.app.processIdentifier && entry.window?.id == next.window?.id
        } ?? firstChoosable())
        makeKeyAndOrderFront(nil)
        makeFirstResponder(searchField)
    }

    func dismiss() {
        guard isVisible else { return }
        closedAt = Date()
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        dismiss()
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case 53: cancel()
        case 36, 76: if selected >= 0 { choose(selected) } // Return, Enter
        case 125: moveSelection(1) // ↓
        case 126: moveSelection(-1) // ↑
        default: super.keyDown(with: event)
        }
    }

    // MARK: - Search

    func controlTextDidChange(_ notification: Notification) {
        reload()
        keyboardMouseLocation = NSEvent.mouseLocation
        select(firstChoosable())
    }

    /// ↑ / ↓, Return and Esc typed in the search field act on the list.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): moveSelection(1)
        case #selector(NSResponder.moveUp(_:)): moveSelection(-1)
        case #selector(NSResponder.insertNewline(_:)): if selected >= 0 { choose(selected) }
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }

    /// Esc: clears the search, or closes the panel when it is empty.
    private func cancel() {
        guard !searchField.stringValue.isEmpty else { return dismiss() }
        searchField.stringValue = ""
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    }

    /// Entries whose app name or window title contains every word of the search, ignoring case and accents.
    private func filtered() -> [SwitcherEntry] {
        let words = searchField.stringValue.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let text = [entry.app.localizedName, entry.window?.title].compactMap { $0 }.joined(separator: " ")
            return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    // MARK: - List

    private func listRows(_ entries: [SwitcherEntry]) -> [RowView] {
        let rows = makeRows(entries)
        guard rows.isEmpty else { return rows }
        let title = searchField.stringValue.isEmpty ? "No Windows" : "No Matches"
        return [RowView(kind: .empty, title: title, detail: nil, icon: nil, entry: nil)]
    }

    private func contentHeight(rowsHeight: CGFloat) -> CGFloat {
        Self.searchHeight + rowsHeight + Self.padding
    }

    /// Rebuilds the rows from the filtered entries and fits the panel to them, keeping its top edge.
    private func reload() {
        rows.forEach { $0.removeFromSuperview() }
        selected = -1
        rows = listRows(filtered())
        var y: CGFloat = 0
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: Self.padding, y: y, width: Self.width - 2 * Self.padding, height: row.kind.height)
            row.autoresizingMask = [.width]
            row.onHover = { [weak self] in self?.hover(index) }
            row.onClick = { [weak self] in self?.choose(index) }
            list.addSubview(row)
            y += row.kind.height
        }
        list.frame = NSRect(x: 0, y: 0, width: Self.width, height: y)
        let height = min(contentHeight(rowsHeight: y), screenFrame.height * Self.maxHeightShare)
        setFrame(NSRect(x: screenFrame.midX - Self.width / 2, y: top - height, width: Self.width, height: height), display: true)
        list.scroll(.zero)
    }

    private func firstChoosable() -> Int {
        rows.firstIndex { $0.entry != nil && $0.kind != .appHeader } ?? rows.firstIndex { $0.entry != nil } ?? -1
    }

    private func makeRows(_ entries: [SwitcherEntry]) -> [RowView] {
        var groups: [(app: NSRunningApplication, entries: [SwitcherEntry])] = []
        for entry in entries {
            if let index = groups.firstIndex(where: { $0.app.processIdentifier == entry.app.processIdentifier }) {
                groups[index].entries.append(entry)
            } else {
                groups.append((entry.app, [entry]))
            }
        }
        var rows: [RowView] = []
        for group in groups {
            let appName = group.app.localizedName ?? ""
            let windows = group.entries.filter { $0.window != nil }
            // An app with one window is one row, named by its app and title, that switches to the window.
            if windows.count == 1, let entry = windows.first {
                let detail = group.app.isHidden ? "Hidden" : entry.window?.isMinimized == true ? "Minimized" : nil
                rows.append(RowView(kind: .app, title: entry.name, detail: detail, icon: group.app.icon, entry: entry))
                continue
            }
            guard !windows.isEmpty else {
                let entry = group.entries[0]
                let detail = !entry.hasWindows ? "No windows" : group.app.isHidden ? "Hidden" : nil
                rows.append(RowView(kind: entry.hasWindows ? .app : .appWithoutWindows, title: appName, detail: detail,
                                    icon: group.app.icon, entry: entry))
                continue
            }
            let count = "\(windows.count) windows"
            rows.append(RowView(kind: .appHeader, title: appName, detail: group.app.isHidden ? "Hidden · \(count)" : count,
                                icon: group.app.icon, entry: SwitcherEntry(app: group.app, hasWindows: true)))
            for entry in windows {
                let title = entry.window.map(\.title).flatMap { $0.isEmpty ? nil : $0 } ?? appName
                rows.append(RowView(kind: .window, title: title, detail: entry.window?.isMinimized == true ? "Minimized" : nil,
                                    icon: nil, entry: entry))
            }
        }
        return rows
    }

    private func hover(_ index: Int) {
        if let location = keyboardMouseLocation {
            guard NSEvent.mouseLocation != location else { return }
            keyboardMouseLocation = nil
        }
        select(index)
    }

    private func moveSelection(_ delta: Int) {
        let choosable = rows.indices.filter { rows[$0].entry != nil }
        guard !choosable.isEmpty else { return }
        let position = choosable.firstIndex(of: selected)
        let next = position.map { min(max($0 + delta, 0), choosable.count - 1) } ?? (delta > 0 ? 0 : choosable.count - 1)
        keyboardMouseLocation = NSEvent.mouseLocation
        select(choosable[next])
        rows[selected].scrollToVisible(rows[selected].bounds.insetBy(dx: 0, dy: -Self.padding))
    }

    private func select(_ index: Int) {
        guard index != selected else { return }
        if rows.indices.contains(selected) { rows[selected].isSelected = false }
        selected = rows.indices.contains(index) && rows[index].entry != nil ? index : -1
        if selected >= 0 { rows[selected].isSelected = true }
    }

    private func choose(_ index: Int) {
        guard rows.indices.contains(index), let entry = rows[index].entry else { return }
        dismiss()
        guard !entry.app.isTerminated else { return }
        onChoose?(entry)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One line of the list: an app, with its icon, or one of its windows, indented under it.
private final class RowView: NSView {
    enum Kind {
        /// An app listed once (Each Window Separately off).
        case app
        /// An app without windows, faded.
        case appWithoutWindows
        /// An app above its windows; choosing it brings the app to the front.
        case appHeader
        case window
        case empty

        var height: CGFloat {
            switch self {
            case .app, .appWithoutWindows, .appHeader, .empty: return 40
            case .window: return 30
            }
        }
    }

    let kind: Kind
    let entry: SwitcherEntry?
    var onHover: (() -> Void)?
    var onClick: (() -> Void)?
    var isSelected = false {
        didSet {
            highlight.isHidden = !isSelected
            let color: NSColor = isSelected ? .alternateSelectedControlTextColor : baseTextColor
            titleLabel.textColor = color
            detailLabel.textColor = isSelected ? color.withAlphaComponent(0.8) : .secondaryLabelColor
            symbol?.contentTintColor = isSelected ? color : .tertiaryLabelColor
        }
    }

    private let highlight = NSView()
    private let titleLabel: NSTextField
    private let detailLabel: NSTextField
    private var symbol: NSImageView?
    private let baseTextColor: NSColor

    init(kind: Kind, title: String, detail: String?, icon: NSImage?, entry: SwitcherEntry?) {
        self.kind = kind
        self.entry = entry
        titleLabel = NSTextField(labelWithString: title)
        detailLabel = NSTextField(labelWithString: detail ?? "")
        baseTextColor = kind == .appWithoutWindows || kind == .empty ? .secondaryLabelColor : .labelColor
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: kind.height))

        highlight.wantsLayer = true
        highlight.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        highlight.layer?.cornerRadius = 8
        highlight.layer?.cornerCurve = .continuous
        highlight.isHidden = true
        highlight.frame = bounds
        highlight.autoresizingMask = [.width, .height]
        addSubview(highlight)

        let leading: CGFloat
        if kind == .window {
            let image = NSImageView(image: NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)!)
            image.symbolConfiguration = .init(pointSize: 12, weight: .regular)
            image.contentTintColor = .tertiaryLabelColor
            image.frame = NSRect(x: 44, y: (kind.height - 16) / 2, width: 18, height: 16)
            addSubview(image)
            symbol = image
            leading = 70
        } else if let icon {
            let image = NSImageView(image: icon)
            image.imageScaling = .scaleProportionallyUpOrDown
            image.frame = NSRect(x: 8, y: (kind.height - 28) / 2, width: 28, height: 28)
            image.alphaValue = kind == .appWithoutWindows ? 0.5 : 1
            addSubview(image)
            leading = 44
        } else {
            leading = 12
        }

        titleLabel.font = kind == .window ? .systemFont(ofSize: 13) : .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = baseTextColor
        titleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .right
        detailLabel.sizeToFit()
        let detailWidth = detail == nil ? 0 : detailLabel.frame.width + 4
        let textHeight: CGFloat = 17
        detailLabel.frame = NSRect(x: bounds.width - 12 - detailWidth, y: (kind.height - textHeight) / 2 - 1,
                                   width: detailWidth, height: textHeight)
        detailLabel.autoresizingMask = [.minXMargin]
        titleLabel.frame = NSRect(x: leading, y: (kind.height - textHeight) / 2,
                                  width: detailLabel.frame.minX - 8 - leading, height: textHeight)
        titleLabel.autoresizingMask = [.width]
        addSubview(titleLabel)
        addSubview(detailLabel)
        toolTip = title
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func mouseMoved(with event: NSEvent) { onHover?() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
}
