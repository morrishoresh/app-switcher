import AppKit

/// Panel that opens an installed application, centered on the screen with the pointer (or where it was last dragged);
/// opened by clicking the menu-bar icon. A grid of the apps in the Applications folders, one folder deep: the most
/// used apps in the first row, then, below a divider, the rest by name. Typing filters them into one grid, names
/// starting with the search first. Arrow keys move, wrapping past either end, Return opens, Esc clears the search or,
/// with it empty, closes, as does a click elsewhere.
final class LauncherPanel: NSPanel, NSSearchFieldDelegate {
    private static let columns = 6
    private static let cellSize = NSSize(width: 96, height: 96)
    private static let padding: CGFloat = 12
    private static let width = CGFloat(columns) * cellSize.width + 2 * padding
    private static let headerHeight: CGFloat = 30
    private static let searchHeight: CGFloat = 44
    private static let dividerHeight: CGFloat = 17
    private static let sectionTitleHeight: CGFloat = 24
    /// Top-left corner the panel was dragged to, kept across launches; without it the panel is centered.
    private static let topLeftKey = "launcherTopLeft"
    private static let cornerRadius: CGFloat = 20
    /// Largest share of the screen's height the panel takes; on shorter screens the grid is less tall than wide.
    private static let maxHeightShare: CGFloat = 0.9
    private static let folders: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/System/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    private struct App {
        let url: URL
        let name: String
    }

    private let searchField = NSSearchField()
    private let scrollView = NSScrollView()
    private let list = FlippedView()
    private let header = BrowserHeader()
    private var apps: [App] = []
    private var icons: [URL: NSImage] = [:]
    private var cells: [LauncherCell] = []
    /// Grid row and column of each cell, counted across sections, for arrow-key moves.
    private var positions: [(row: Int, column: Int)] = []
    private var selected = -1
    /// Pointer location at the last selection by key, so cells scrolled under a still pointer do not take the selection.
    private var keyboardMouseLocation: NSPoint?
    /// Top-left corner and visible frame of the screen the panel is on; it keeps its top edge while the filter
    /// changes its height.
    private var top: CGFloat = 0
    private var left: CGFloat = 0
    private var screenFrame = NSRect.zero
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

        searchField.placeholderString = "Open application"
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

        contentView = AppBrowserPanel.background(around: container, cornerRadius: Self.cornerRadius)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        apps = Self.installedApps()
        searchField.stringValue = ""
        // A dragged position on a screen that is no longer attached falls back to the middle of the pointer's screen.
        if let topLeft = savedTopLeft,
           let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(topLeft) }) {
            screenFrame = screen.visibleFrame
            left = min(max(topLeft.x, screenFrame.minX), screenFrame.maxX - Self.width)
            top = min(topLeft.y, screenFrame.maxY)
            header.showsReset = true
            reload()
        } else {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
            screenFrame = screen.visibleFrame
            left = screenFrame.midX - Self.width / 2
            top = screenFrame.maxY
            reload()
            center(height: frame.height)
            setFrameOrigin(NSPoint(x: left, y: top - frame.height))
            header.showsReset = false
        }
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
        case 36, 76: open(selected) // Return, Enter
        case 123: moveHorizontally(-1) // ←
        case 124: moveHorizontally(1) // →
        case 125: moveVertically(1) // ↓
        case 126: moveVertically(-1) // ↑
        default: super.keyDown(with: event)
        }
    }

    // MARK: - Position

    /// Centers a panel `height` tall on `screenFrame`.
    private func center(height: CGFloat) {
        left = screenFrame.midX - Self.width / 2
        top = screenFrame.midY + height / 2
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

    // MARK: - Search

    func controlTextDidChange(_ notification: Notification) {
        reload()
    }

    /// Arrow keys, Return and Esc typed in the search field act on the grid.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveLeft(_:)): moveHorizontally(-1)
        case #selector(NSResponder.moveRight(_:)): moveHorizontally(1)
        case #selector(NSResponder.moveDown(_:)): moveVertically(1)
        case #selector(NSResponder.moveUp(_:)): moveVertically(-1)
        case #selector(NSResponder.insertNewline(_:)): open(selected)
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }

    /// Esc: clears the search, or closes the panel when it is empty.
    private func cancel() {
        guard !searchField.stringValue.isEmpty else { return dismiss() }
        searchField.stringValue = ""
        reload()
    }

    /// The sections of the grid. With no search: the most used apps (one row; none before any use is recorded), then
    /// the rest by name. With a search: one section of the apps whose name contains every word of the search,
    /// ignoring case and accents, names starting with the search first.
    private func sections() -> [[App]] {
        let search = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !search.isEmpty else {
            let counts = AppUsage.counts
            let used: [(app: App, count: Int)] = apps.compactMap { app in
                counts[AppUsage.path(app.url)].map { (app, $0) }
            }
            let frequent = used.sorted { (a: (app: App, count: Int), b: (app: App, count: Int)) -> Bool in
                if a.count != b.count { return a.count > b.count }
                return a.app.name.localizedStandardCompare(b.app.name) == .orderedAscending
            }.prefix(Self.columns).map { $0.app }
            let frequentURLs = Set(frequent.map(\.url))
            return [frequent, apps.filter { !frequentURLs.contains($0.url) }].filter { !$0.isEmpty }
        }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let words = search.split(whereSeparator: \.isWhitespace)
        let matching = apps.filter { app in words.allSatisfy { app.name.range(of: $0, options: options) != nil } }
        let prefixed = matching.filter { $0.name.range(of: search, options: options.union(.anchored)) != nil }
        let prefixedURLs = Set(prefixed.map(\.url))
        return [prefixed + matching.filter { !prefixedURLs.contains($0.url) }]
    }

    // MARK: - Grid

    /// Rebuilds the grid from the sections, selects the first app and sizes the panel, keeping its top edge.
    private func reload() {
        list.subviews.forEach { $0.removeFromSuperview() }
        cells = []
        positions = []
        selected = -1
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL.map(AppUsage.path) })
        var y: CGFloat = 0
        var gridRow = 0
        let sections = self.sections().filter { !$0.isEmpty }
        // Without a search, the most used apps and the rest are each titled.
        let titles = searchField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty && sections.count > 1
            ? ["Frequently Used", "All Applications"] : []
        for (index, section) in sections.enumerated() {
            if titles.indices.contains(index) {
                if index > 0 { y += 6 }
                let title = LauncherSectionTitle(titles[index])
                title.frame = NSRect(x: Self.padding + 10, y: y, width: Self.width - 2 * Self.padding - 20,
                                     height: Self.sectionTitleHeight)
                list.addSubview(title)
                y += Self.sectionTitleHeight
            } else if index > 0 {
                let divider = NSBox()
                divider.boxType = .separator
                divider.frame = NSRect(x: Self.padding + 8, y: y + (Self.dividerHeight - 1) / 2,
                                       width: Self.width - 2 * Self.padding - 16, height: 1)
                list.addSubview(divider)
                y += Self.dividerHeight
            }
            for (offset, app) in section.enumerated() {
                let column = offset % Self.columns
                if offset > 0 && column == 0 {
                    y += Self.cellSize.height
                    gridRow += 1
                }
                let cell = LauncherCell(name: app.name, icon: icon(for: app.url), url: app.url,
                                        running: running.contains(AppUsage.path(app.url)))
                cell.frame = NSRect(origin: NSPoint(x: Self.padding + CGFloat(column) * Self.cellSize.width, y: y),
                                    size: Self.cellSize)
                let cellIndex = cells.count
                cell.onHover = { [weak self] in self?.hover(cellIndex) }
                cell.onClick = { [weak self] in self?.open(cellIndex) }
                cell.onDragExit = { [weak self] in self?.dismiss() }
                list.addSubview(cell)
                cells.append(cell)
                positions.append((gridRow, column))
            }
            y += Self.cellSize.height
            gridRow += 1
        }
        if cells.isEmpty {
            let label = NSTextField(labelWithString: "No Matches")
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.frame = NSRect(x: 0, y: 12, width: Self.width, height: 17)
            list.addSubview(label)
            y = 40
        }
        list.frame = NSRect(x: 0, y: 0, width: Self.width, height: y)
        // The grid is square, whatever the search leaves in it; more apps scroll.
        let gridSide = CGFloat(Self.columns) * Self.cellSize.width
        let height = min(Self.headerHeight + Self.searchHeight + gridSide + Self.padding,
                         screenFrame.height * Self.maxHeightShare)
        setFrame(NSRect(x: left, y: max(top - height, screenFrame.minY), width: Self.width, height: height),
                 display: true)
        list.scroll(.zero)
        keyboardMouseLocation = NSEvent.mouseLocation
        select(0)
    }

    private func icon(for url: URL) -> NSImage {
        if let icon = icons[url] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[url] = icon
        return icon
    }

    private func hover(_ index: Int) {
        if let location = keyboardMouseLocation {
            guard NSEvent.mouseLocation != location else { return }
            keyboardMouseLocation = nil
        }
        select(index)
    }

    /// ← for -1, → for 1; past the last app comes the first again, and the other way round.
    private func moveHorizontally(_ delta: Int) {
        guard !cells.isEmpty else { return }
        let next = selected < 0 ? (delta > 0 ? 0 : cells.count - 1) : (selected + delta + cells.count) % cells.count
        selectByKey(next)
    }

    /// ↓ for 1, ↑ for -1: the app in the same column of the next or previous row, or the row's last app when it is
    /// shorter; past the last row comes the first again, and the other way round.
    private func moveVertically(_ delta: Int) {
        guard let lastRow = positions.last?.row else { return }
        guard positions.indices.contains(selected) else { return selectByKey(delta > 0 ? 0 : cells.count - 1) }
        let current = positions[selected]
        let row = (current.row + delta + lastRow + 1) % (lastRow + 1)
        let inRow = positions.indices.filter { positions[$0].row == row }
        guard let next = inRow.last(where: { positions[$0].column <= current.column }) ?? inRow.first else { return }
        selectByKey(next)
    }

    private func selectByKey(_ index: Int) {
        keyboardMouseLocation = NSEvent.mouseLocation
        select(index)
        cells[selected].scrollToVisible(cells[selected].bounds.insetBy(dx: 0, dy: -Self.padding))
    }

    private func select(_ index: Int) {
        guard index != selected else { return }
        if cells.indices.contains(selected) { cells[selected].isSelected = false }
        selected = cells.indices.contains(index) ? index : -1
        if selected >= 0 { cells[selected].isSelected = true }
    }

    private func open(_ index: Int) {
        guard cells.indices.contains(index) else { return }
        let url = cells[index].url
        dismiss()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                log.error("Opening \(url.path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Apps

    /// `.app` bundles in the Applications folders and their subfolders (Utilities, vendor folders), by name, each
    /// bundle once.
    private static func installedApps() -> [App] {
        let manager = FileManager.default
        var seen: Set<String> = []
        var apps: [App] = []
        func add(_ url: URL) {
            guard seen.insert(AppUsage.path(url)).inserted else { return }
            let name = manager.displayName(atPath: url.path)
            apps.append(App(url: url, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name))
        }
        func contents(_ folder: URL) -> [URL] {
            (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                              options: [.skipsHiddenFiles])) ?? []
        }
        for folder in folders {
            for item in contents(folder) {
                if item.pathExtension == "app" {
                    add(item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    contents(item).filter { $0.pathExtension == "app" }.forEach(add)
                }
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// One app in the launcher grid: its icon, its name under it and, while it runs, a dot under the name.
/// Dragging it out drops the app's file URL elsewhere, as from Launchpad: the Dock, AppTray or another app adds it,
/// and Finder or the desktop makes an alias.
private final class LauncherCell: NSView, NSDraggingSource {
    private static let iconSide: CGFloat = 56
    /// Distance the pointer moves with the button down before a click becomes a drag.
    private static let dragThreshold: CGFloat = 4

    let url: URL
    var onHover: (() -> Void)?
    var onClick: (() -> Void)?
    /// Called once when a drag of the cell leaves the panel, so the panel can close and uncover what is under it.
    var onDragExit: (() -> Void)?

    private var mouseDownPoint: NSPoint?
    private var exitedPanel = false
    /// Shown as AppTray shows the app under the pointer: a faint rounded fill, and the icon rising with its shadow
    /// spreading.
    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            highlight.isHidden = !isSelected
            lift(isSelected)
        }
    }

    private let highlight = NSView()
    private let iconHost = NSView()
    private let iconLayer = CALayer()
    private let nameLabel: NSTextField

    init(name: String, icon: NSImage, url: URL, running: Bool) {
        self.url = url
        nameLabel = NSTextField(labelWithString: name)
        super.init(frame: NSRect(x: 0, y: 0, width: 96, height: 96))

        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 10
        highlight.layer?.cornerCurve = .continuous
        highlight.layer?.borderWidth = 0.5
        highlight.isHidden = true
        highlight.frame = bounds.insetBy(dx: 6, dy: 2)
        highlight.autoresizingMask = [.width, .height]
        addSubview(highlight)
        updateColors()

        // A layer of its own, centered in an unflipped host, so it scales about its center and +y lifts it.
        iconHost.wantsLayer = true
        iconHost.frame = NSRect(x: (bounds.width - Self.iconSide) / 2, y: 8, width: Self.iconSide, height: Self.iconSide)
        iconLayer.bounds = CGRect(x: 0, y: 0, width: Self.iconSide, height: Self.iconSide)
        iconLayer.position = CGPoint(x: Self.iconSide / 2, y: Self.iconSide / 2)
        iconLayer.contents = icon
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        iconLayer.shadowColor = NSColor.black.cgColor
        // The shape of a macOS app icon, so the shadow needs no offscreen pass over each icon's pixels.
        iconLayer.shadowPath = CGPath(roundedRect: iconLayer.bounds.insetBy(dx: 5.5, dy: 5.5), cornerWidth: 10,
                                      cornerHeight: 10, transform: nil)
        applyLift(false)
        iconHost.layer?.addSublayer(iconLayer)
        addSubview(iconHost)

        nameLabel.font = .systemFont(ofSize: 11)
        nameLabel.textColor = .labelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.frame = NSRect(x: 6, y: 67, width: bounds.width - 12, height: 15)
        addSubview(nameLabel)

        if running {
            let dot = NSView(frame: NSRect(x: bounds.midX - 2, y: 85, width: 4, height: 4))
            dot.wantsLayer = true
            dot.layer?.backgroundColor = NSColor.secondaryLabelColor.cgColor
            dot.layer?.cornerRadius = 2
            addSubview(dot)
        }
        toolTip = name
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(running ? "\(name), running" : name)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        iconLayer.contentsScale = window?.backingScaleFactor ?? iconLayer.contentsScale
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            highlight.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            highlight.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        }
    }

    /// Springs the icon up and its shadow out, or back.
    private func lift(_ lifted: Bool) {
        let from = iconLayer.presentation() ?? iconLayer
        let values: [(String, Any?)] = [
            ("transform", NSValue(caTransform3D: from.transform)),
            ("shadowOpacity", from.shadowOpacity),
            ("shadowRadius", from.shadowRadius),
            ("shadowOffset", NSValue(size: from.shadowOffset)),
        ]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyLift(lifted)
        CATransaction.commit()
        for (key, fromValue) in values {
            let spring = CASpringAnimation(perceptualDuration: 0.25, bounce: 0.35)
            spring.keyPath = key
            spring.fromValue = fromValue
            spring.duration = spring.settlingDuration
            iconLayer.add(spring, forKey: key)
        }
    }

    private func applyLift(_ lifted: Bool) {
        iconLayer.transform = lifted
            ? CATransform3DScale(CATransform3DMakeTranslation(0, 2, 0), 1.08, 1.08, 1)
            : CATransform3DIdentity
        iconLayer.shadowOpacity = lifted ? 0.35 : 0.2
        iconLayer.shadowRadius = lifted ? 6 : 2.5
        iconLayer.shadowOffset = CGSize(width: 0, height: lifted ? -4 : -1.5)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func mouseMoved(with event: NSEvent) { onHover?() }
    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) >= Self.dragThreshold
        else { return }
        mouseDownPoint = nil
        exitedPanel = false
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(iconHost.frame, contents: iconLayer.contents)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        if mouseDownPoint != nil, bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    // MARK: - NSDraggingSource

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Nothing in the panel takes the app, not even the search field as text.
        guard context == .outsideApplication else { return [] }
        // Finder copies an app it is allowed to copy and moves one it is allowed to move; an alias is what is meant.
        return Self.finderIsUnder(NSEvent.mouseLocation) ? .link : [.copy, .link, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard !exitedPanel, let window, !window.frame.contains(screenPoint) else { return }
        exitedPanel = true
        // The panel closes, so a drop that nothing takes has nowhere to slide back to.
        session.animatesToStartingPositionsOnCancelOrFail = false
        onDragExit?()
    }

    /// Whether the frontmost window at `point` (screen coordinates) is Finder's: a Finder window or the desktop.
    private static func finderIsUnder(_ point: NSPoint) -> Bool {
        guard let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return false }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // The drag image and the cursor sit above every window that could take the drop.
        let topLevel = Int(CGWindowLevelForKey(.draggingWindow))
        let flipped = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
        let frontmost = windows.first { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  info[kCGWindowLayer as String] as? Int ?? 0 < topLevel,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo)
            else { return false }
            return bounds.contains(flipped)
        }
        // Past every window is the desktop, which Finder draws.
        guard let frontmost else { return true }
        let pid = frontmost[kCGWindowOwnerPID as String] as? pid_t ?? 0
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder"
    }
}

/// Title of a launcher section, followed by a hairline to the right edge.
private final class LauncherSectionTitle: NSView {
    private static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private let title: String

    init(_ title: String) {
        self.title = title
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let width = MenuButton.textWidth(title, font: Self.font)
        MenuButton.draw(title, font: Self.font, color: .secondaryLabelColor,
                        in: NSRect(x: 0, y: 0, width: width, height: bounds.height))
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSRect(x: width + 8, y: bounds.midY, width: max(0, bounds.width - width - 8), height: 1).fill()
    }
}
