import AppKit

/// Scrollable list of what the ⌘⇥ switcher lists, centered on the screen with the pointer; opened with ⌥⇥, which, pressed again, steps through the apps, windows and tabs; ⌃⇥ steps back. With Each Window Separately on, the windows of an app with more than one are listed
/// under it, and the tabs of windows that have a tab bar under their window; tabs are looked up after the panel
/// opens, as they take the slowest Accessibility calls. Typing filters the list by app name, window title and tab
/// title. ↑ / ↓ move, wrapping past either end, Return or Tab switches, Esc clears the search or, with it empty, closes, as does a click elsewhere.
final class AppBrowserPanel: NSPanel, NSSearchFieldDelegate {
    /// Called with the chosen entry, and the tab of its window to select, after the panel has closed.
    var onChoose: ((SwitcherEntry, TabInfo?) -> Void)?

    private static let width: CGFloat = 520
    private static let padding: CGFloat = 8
    /// Close button, move strip and Reset Position button along the top.
    private static let headerHeight: CGFloat = 30
    private static let searchHeight: CGFloat = 40
    /// Top-left corner the panel was dragged to, kept across launches; without it the panel is centered.
    private static let topLeftKey = "browserTopLeft"
    private static let cornerRadius: CGFloat = 20
    /// Largest share of the screen's height the panel takes before it scrolls.
    private static let maxHeightShare: CGFloat = 0.7

    private let searchField = NSSearchField()
    private let scrollView = NSScrollView()
    private let list = FlippedView()
    private var entries: [SwitcherEntry] = []
    /// Tabs of the listed windows, from the last lookup; shown until the lookup for this opening replaces them.
    private var tabs: [CGWindowID: [TabInfo]] = [:]
    /// Counts tab lookups, so a lookup that finishes after a newer one started is dropped.
    private var tabLookup = 0
    private var rows: [RowView] = []
    private var selected = -1
    /// Pointer location at the last selection by key, so rows scrolled under a still pointer do not take the selection.
    private var keyboardMouseLocation: NSPoint?
    /// Top-left corner and visible frame of the screen the panel is on; it keeps its top edge while the filter
    /// changes its height.
    private var top: CGFloat = 0
    private var left: CGFloat = 0
    private var screenFrame = NSRect.zero
    private let header = BrowserHeader()
    private var savedTopLeft: NSPoint? {
        get { UserDefaults.standard.string(forKey: Self.topLeftKey).map(NSPointFromString) }
        set { UserDefaults.standard.set(newValue.map(NSStringFromPoint), forKey: Self.topLeftKey) }
    }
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

        header.frame = NSRect(x: 0, y: 6, width: Self.width, height: Self.headerHeight - 6)
        header.autoresizingMask = [.width]
        header.onClose = { [weak self] in self?.dismiss() }
        header.onResetPosition = { [weak self] in self?.resetPosition() }
        header.onMoveEnd = { [weak self] in self?.endMove() }
        container.addSubview(header)

        searchField.placeholderString = "Search apps and windows"
        searchField.font = .systemFont(ofSize: 15)
        searchField.controlSize = .large
        searchField.focusRingType = .none
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self
        searchField.frame = NSRect(x: 2 * Self.padding, y: Self.headerHeight + 4, width: Self.width - 4 * Self.padding,
                                   height: 28)
        searchField.autoresizingMask = [.width]
        container.addSubview(searchField)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: Self.padding, right: 0)
        scrollView.documentView = list
        let listTop = Self.headerHeight + Self.searchHeight
        scrollView.frame = NSRect(x: 0, y: listTop, width: Self.width, height: 200 - listTop)
        scrollView.autoresizingMask = [.width, .height]
        container.addSubview(scrollView)

        contentView = Self.background(around: container, cornerRadius: Self.cornerRadius)
    }

    /// Glass (or, before macOS 26, a HUD material) with rounded corners behind `container`.
    static func background(around container: NSView, cornerRadius: CGFloat) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.contentView = container
            return glass
        }
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = SwitcherPanel.roundedMask(radius: cornerRadius)
        container.frame = background.bounds
        background.addSubview(container)
        return background
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Lists `entries` in their order, grouping each app's windows under it, and selects the one ⌘⇥ would select
    /// first: the entry after the front one.
    func show(entries: [SwitcherEntry]) {
        self.entries = entries
        searchField.stringValue = ""
        let mouse = NSEvent.mouseLocation
        // A dragged position on a screen that is no longer attached falls back to the middle of the pointer's screen.
        if let topLeft = savedTopLeft,
           let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(topLeft) }) {
            screenFrame = screen.visibleFrame
            left = min(max(topLeft.x, screenFrame.minX), screenFrame.maxX - Self.width)
            top = min(topLeft.y, screenFrame.maxY)
            header.showsReset = true
        } else {
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
            screenFrame = screen.visibleFrame
            center(height: contentHeight(rowsHeight: makeRows().reduce(0) { $0 + $1.kind.height }))
            header.showsReset = false
        }
        reload()
        keyboardMouseLocation = mouse
        let next = entries.count > 1 ? entries[1] : entries.first
        select(rows.firstIndex { row in
            guard let entry = row.entry, let next, row.kind != .appHeader, row.tab == nil else { return false }
            return entry.app.processIdentifier == next.app.processIdentifier && entry.window?.id == next.window?.id
        } ?? firstChoosable())
        makeKeyAndOrderFront(nil)
        makeFirstResponder(searchField)
        lookUpTabs()
    }

    /// Looks up the tabs of the listed windows off the main thread, then adds them to the list, keeping the selection.
    private func lookUpTabs() {
        tabLookup += 1
        let lookup = tabLookup
        var apps: [NSRunningApplication] = []
        for entry in entries where entry.window != nil && !apps.contains(entry.app) { apps.append(entry.app) }
        guard !apps.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let spaceWindows = WindowScanner.windowsInSpaces()
            var lists = [[WindowInfo]](repeating: [], count: apps.count)
            lists.withUnsafeMutableBufferPointer { buffer in
                DispatchQueue.concurrentPerform(iterations: apps.count) { i in
                    buffer[i] = AppWindows.windows(of: apps[i], spaceWindows: spaceWindows)
                }
            }
            let found = Dictionary(lists.joined().map { ($0.id, $0.tabs) }, uniquingKeysWith: { first, _ in first })
            DispatchQueue.main.async {
                guard let self, self.tabLookup == lookup, self.isVisible else { return }
                self.tabs = found
                self.reload(keepingSelection: true)
            }
        }
    }

    /// Centers a panel `height` tall, capped like the list, on `screenFrame`.
    private func center(height: CGFloat) {
        left = screenFrame.midX - Self.width / 2
        top = screenFrame.midY + min(height, screenFrame.height * Self.maxHeightShare) / 2
    }

    /// Called when the header's move strip finishes dragging the panel.
    private func endMove() {
        savedTopLeft = NSPoint(x: frame.minX, y: frame.maxY)
        left = frame.minX
        top = frame.maxY
        screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? screenFrame
        header.showsReset = true
    }

    private func resetPosition() {
        savedTopLeft = nil
        center(height: frame.height)
        setFrameOrigin(NSPoint(x: left, y: top - frame.height))
        header.showsReset = false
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

    /// ⌃⇥, with or without ⌥, steps back as ⌥⇥ steps forward. ⌃ key events come here before the search field.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.keyCode == 48, event.modifierFlags.contains(.control) else { return super.performKeyEquivalent(with: event) }
        selectNextEntry(backward: true)
        return true
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case 53: cancel()
        case 36, 76, 48: if selected >= 0 { choose(selected) } // Return, Enter, Tab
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

    /// ↑ / ↓, Return, Tab and Esc typed in the search field act on the list.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): moveSelection(1)
        case #selector(NSResponder.moveUp(_:)): moveSelection(-1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if selected >= 0 { choose(selected) }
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

    /// Whether `text` contains every word of the search, ignoring case and accents; true with no search.
    private func matches(_ text: String) -> Bool {
        let words = searchField.stringValue.split(whereSeparator: \.isWhitespace)
        return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    // MARK: - List

    private func contentHeight(rowsHeight: CGFloat) -> CGFloat {
        Self.headerHeight + Self.searchHeight + rowsHeight + Self.padding
    }

    /// Rebuilds the rows from the entries and tabs that match the search and fits the panel to them, keeping its top
    /// edge. With `keepingSelection`, the selected row stays selected and the list keeps its scroll position.
    private func reload(keepingSelection: Bool = false) {
        let selectedKey = keepingSelection && rows.indices.contains(selected) ? rows[selected].key : nil
        rows.forEach { $0.removeFromSuperview() }
        selected = -1
        rows = makeRows()
        if rows.isEmpty {
            let title = searchField.stringValue.isEmpty ? "No Windows" : "No Matches"
            rows = [RowView(kind: .empty, title: title, detail: nil, icon: nil, entry: nil)]
        }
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
        setFrame(NSRect(x: left, y: max(top - height, screenFrame.minY),
                        width: Self.width, height: height), display: true)
        if let selectedKey {
            select(rows.firstIndex { $0.key == selectedKey } ?? firstChoosable())
        } else {
            list.scroll(.zero)
        }
    }

    private func firstChoosable() -> Int {
        rows.firstIndex { $0.entry != nil && $0.kind != .appHeader } ?? rows.firstIndex { $0.entry != nil } ?? -1
    }

    /// Entries grouped by app in their order. An app with one window is one row, named by its app and title; the
    /// windows of an app with more are listed under it. Tabs follow their window. With a search, a window whose app
    /// name and title match is listed with all its tabs, and otherwise with the tabs whose app name and title match.
    private func makeRows() -> [RowView] {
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
            let windowEntries = group.entries.filter { $0.window != nil }
            guard !windowEntries.isEmpty else {
                let entry = group.entries[0]
                guard matches(appName) else { continue }
                let detail = !entry.hasWindows ? "No windows" : group.app.isHidden ? "Hidden" : nil
                rows.append(RowView(kind: entry.hasWindows ? .app : .appWithoutWindows, title: appName, detail: detail,
                                    icon: group.app.icon, entry: entry))
                continue
            }
            var windows: [(entry: SwitcherEntry, tabs: [IndexedTab])] = []
            for entry in windowEntries {
                guard let window = entry.window else { continue }
                let all = (tabs[window.id] ?? []).enumerated().map { IndexedTab(index: $0.offset, tab: $0.element) }
                if matches(appName + " " + window.title) {
                    windows.append((entry, all))
                    continue
                }
                let shown = all.filter { matches(appName + " " + $0.tab.title) }
                if !shown.isEmpty { windows.append((entry, shown)) }
            }
            if windows.count == 1, let window = windows.first {
                let detail = group.app.isHidden ? "Hidden" : window.entry.window?.isMinimized == true ? "Minimized" : nil
                let windowTitle = window.entry.window?.title ?? ""
                rows.append(RowView(kind: .app, title: appName, detail: detail, icon: group.app.icon,
                                    entry: window.entry,
                                    secondaryTitle: windowTitle.isEmpty || windowTitle == appName ? nil : windowTitle))
                rows += tabRows(window.tabs, of: window.entry, indent: 1)
                continue
            }
            guard !windows.isEmpty else { continue }
            let count = "\(windows.count) windows"
            rows.append(RowView(kind: .appHeader, title: appName, detail: group.app.isHidden ? "Hidden · \(count)" : count,
                                icon: group.app.icon, entry: SwitcherEntry(app: group.app, hasWindows: true)))
            for window in windows {
                let title = window.entry.window.flatMap { $0.title.isEmpty ? nil : $0.title } ?? appName
                rows.append(RowView(kind: .window, title: title,
                                    detail: window.entry.window?.isMinimized == true ? "Minimized" : nil,
                                    icon: nil, entry: window.entry))
                rows += tabRows(window.tabs, of: window.entry, indent: 2)
            }
        }
        return rows
    }

    private struct IndexedTab {
        let index: Int
        let tab: TabInfo
    }

    private func tabRows(_ tabs: [IndexedTab], of entry: SwitcherEntry, indent: Int) -> [RowView] {
        tabs.map { item in
            RowView(kind: .tab(indent: indent), title: item.tab.title.isEmpty ? "Untitled" : item.tab.title,
                    detail: item.tab.isSelected ? "Current" : nil, icon: nil, entry: entry, tab: item.tab,
                    tabIndex: item.index)
        }
    }

    private func hover(_ index: Int) {
        if let location = keyboardMouseLocation {
            guard NSEvent.mouseLocation != location else { return }
            keyboardMouseLocation = nil
        }
        select(index)
    }

    /// Selects the next app, window or tab, skipping app rows above their windows; after the last, the first.
    /// `backward` selects the previous one instead; before the first, the last.
    func selectNextEntry(backward: Bool = false) {
        let entries = rows.indices.filter { rows[$0].entry != nil && rows[$0].kind != .appHeader }
        guard let first = entries.first, let last = entries.last else { return }
        let next = backward ? entries.last { $0 < selected } ?? last : entries.first { $0 > selected } ?? first
        keyboardMouseLocation = NSEvent.mouseLocation
        select(next)
        rows[next].scrollToVisible(rows[next].bounds.insetBy(dx: 0, dy: -Self.padding))
    }

    /// ↓ for 1, ↑ for -1; also called for each repeat of a held ⌥⇥.
    func moveSelection(_ delta: Int) {
        let choosable = rows.indices.filter { rows[$0].entry != nil }
        guard !choosable.isEmpty else { return }
        let position = choosable.firstIndex(of: selected)
        // Past the last row comes the first again, and the other way round.
        let next = position.map { ($0 + delta % choosable.count + choosable.count) % choosable.count }
            ?? (delta > 0 ? 0 : choosable.count - 1)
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
        let tab = rows[index].tab
        dismiss()
        guard !entry.app.isTerminated else { return }
        onChoose?(entry, tab)
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One line of the list: an app, with its icon, one of its windows, indented under it, or a tab, indented under its
/// window.
private final class RowView: NSView {
    enum Kind: Equatable {
        /// An app listed once (Each Window Separately off).
        case app
        /// An app without windows, faded.
        case appWithoutWindows
        /// An app above its windows; choosing it brings the app to the front.
        case appHeader
        case window
        /// Indented one step under an app's only window, two under one of several windows.
        case tab(indent: Int)
        case empty

        var height: CGFloat {
            switch self {
            case .app, .appWithoutWindows, .appHeader, .empty: return 40
            case .window: return 30
            case .tab: return 26
            }
        }
    }

    let kind: Kind
    let entry: SwitcherEntry?
    let tab: TabInfo?
    /// Names the row's app, window and tab, to find it again after the list is rebuilt.
    let key: String
    var onHover: (() -> Void)?
    var onClick: (() -> Void)?
    var isSelected = false {
        didSet {
            highlight.isHidden = !isSelected
            updateTitle()
            detailBadge?.isSelected = isSelected
            symbol?.contentTintColor = isSelected ? .alternateSelectedControlTextColor : .tertiaryLabelColor
        }
    }

    private let highlight = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let title: String
    /// Shown after the title in a lighter weight and color, e.g. the window title after its app's name.
    private let secondaryTitle: String?
    private var detailBadge: BadgeView?
    private var symbol: NSImageView?
    private let baseTextColor: NSColor

    init(kind: Kind, title: String, detail: String?, icon: NSImage?, entry: SwitcherEntry?, tab: TabInfo? = nil,
         tabIndex: Int? = nil, secondaryTitle: String? = nil) {
        self.kind = kind
        self.entry = entry
        self.tab = tab
        self.title = title
        self.secondaryTitle = secondaryTitle
        key = [kind == .appHeader ? "header" : "row", entry.map { "\($0.app.processIdentifier)" } ?? "",
               entry?.window.map { "\($0.id)" } ?? "", tabIndex.map { "\($0)" } ?? ""].joined(separator: "|")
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
        let symbolName: String?, symbolX: CGFloat
        switch kind {
        case .window: (symbolName, symbolX) = ("macwindow", 44)
        case .tab(let indent): (symbolName, symbolX) = ("rectangle.topthird.inset.filled", 18 + 26 * CGFloat(indent))
        default: (symbolName, symbolX) = (nil, 0)
        }
        if let symbolName {
            let image = NSImageView(image: NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) ?? NSImage())
            image.symbolConfiguration = .init(pointSize: kind == .window ? 12 : 10, weight: .regular)
            image.contentTintColor = .tertiaryLabelColor
            image.frame = NSRect(x: symbolX, y: (kind.height - 16) / 2, width: 18, height: 16)
            addSubview(image)
            symbol = image
            leading = symbolX + 26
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

        titleLabel.lineBreakMode = .byTruncatingTail
        updateTitle()
        var titleEnd = bounds.width - 12
        if let detail {
            // The current tab's badge takes the accent color; the others are neutral.
            let badge = BadgeView(text: detail, isAccent: tab?.isSelected == true)
            let width = badge.naturalWidth
            badge.frame = NSRect(x: bounds.width - 10 - width, y: (kind.height - BadgeView.height) / 2,
                                 width: width, height: BadgeView.height)
            badge.autoresizingMask = [.minXMargin]
            addSubview(badge)
            detailBadge = badge
            titleEnd = badge.frame.minX - 8
        }
        let textHeight: CGFloat = 17
        titleLabel.frame = NSRect(x: leading, y: (kind.height - textHeight) / 2,
                                  width: titleEnd - leading, height: textHeight)
        titleLabel.autoresizingMask = [.width]
        addSubview(titleLabel)
        toolTip = secondaryTitle.map { "\(title) – \($0)" } ?? title
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The title, then the secondary title in a regular weight and a secondary color; white on the selection.
    private func updateTitle() {
        let font: NSFont
        switch kind {
        case .window: font = .systemFont(ofSize: 13)
        case .tab: font = .systemFont(ofSize: 12)
        default: font = .systemFont(ofSize: 13, weight: .semibold)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let primary: NSColor = isSelected ? .alternateSelectedControlTextColor : baseTextColor
        let text = NSMutableAttributedString(string: title, attributes: [.font: font, .foregroundColor: primary,
                                                                        .paragraphStyle: style])
        if let secondaryTitle {
            let secondary: NSColor = isSelected ? primary.withAlphaComponent(0.8) : .secondaryLabelColor
            text.append(NSAttributedString(string: "  ·  ", attributes: [
                .font: NSFont.systemFont(ofSize: 13), .paragraphStyle: style,
                .foregroundColor: isSelected ? primary.withAlphaComponent(0.6) : NSColor.tertiaryLabelColor,
            ]))
            text.append(NSAttributedString(string: secondaryTitle, attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: secondary, .paragraphStyle: style,
            ]))
        }
        titleLabel.attributedStringValue = text
    }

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

/// Capsule with a short status, such as "Minimized" or "2 windows", at the end of a row.
private final class BadgeView: NSView {
    static let height: CGFloat = 18
    private static let font = NSFont.systemFont(ofSize: 10.5, weight: .medium)

    var isSelected = false {
        didSet { if isSelected != oldValue { needsDisplay = true } }
    }
    private let text: String
    private let isAccent: Bool

    init(text: String, isAccent: Bool) {
        self.text = text
        self.isAccent = isAccent
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    var naturalWidth: CGFloat { MenuButton.textWidth(text, font: Self.font) + 14 }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        let fill: NSColor, color: NSColor
        if isSelected {
            fill = NSColor.white.withAlphaComponent(0.22)
            color = .alternateSelectedControlTextColor
        } else if isAccent {
            fill = NSColor.controlAccentColor.withAlphaComponent(0.2)
            color = .controlAccentColor
        } else {
            fill = NSColor.labelColor.withAlphaComponent(0.08)
            color = .secondaryLabelColor
        }
        fill.setFill()
        path.fill()
        MenuButton.draw(text, font: Self.font, color: color, in: bounds, alignment: .center)
    }
}
