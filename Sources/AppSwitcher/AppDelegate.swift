import AppKit
import Carbon.HIToolbox
import ServiceManagement
import os

let log = Logger(subsystem: "com.morrishoresh.AppSwitcher", category: "app")

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let tracker = AppTracker()
    private lazy var controller = SwitcherController(tracker: tracker)
    private lazy var eventTap = EventTap(controller: controller)
    private let dockPreview = DockPreviewController()
    private var quitsAfterMenuCloses = false
    private var statusItem: NSStatusItem!
    /// ⌥⇥: what the ⌘⇥ switcher lists, in its order, in a panel in the middle of the screen.
    private let browser = AppBrowserPanel()
    /// Left click on the status item: a panel that opens an installed application.
    private let launcher = LauncherPanel()
    /// ⌥⇥, anywhere, opens `browser`, then each press selects the next entry; releasing ⌥ leaves it open.
    private var browserHotKey: HotKey?
    private var launcherHotKey: HotKey?
    /// Steps the browser down while ⌥⇥ is held, as a held ↓ does; Carbon hot keys do not auto-repeat.
    private var browserRepeat: Timer?
    /// Right click (or ⌃-click) on the status item: the settings.
    private let settingsMenu = NSMenu()
    private var retryTimer: Timer?
    private static let enabledKey = "enabled"
    private static let showWindowlessKey = "showAppsWithoutWindows"
    private static let dockPreviewsKey = "dockPreviews"
    private static let switcherPreviewsKey = "switcherPreviews"
    private static let eachWindowKey = "switcherEachWindow"
    private static let switcherPreviewWidthKey = "switcherPreviewWidth"
    private static let switcherOthersScaleKey = "switcherOthersScale"
    private static let dockPreviewWidthKey = "dockPreviewWidth"
    private static let appsPerRowKey = "switcherAppsPerRow"
    /// Before blur was per desktop: on or off everywhere.
    private static let legacyBlurKey = "blurBackground"
    /// The desktop used to be blurred only with its own setting; it is now blurred with the apps.
    private static let legacyBlurDesktopKey = "blurDesktop"
    /// UUIDs of the desktops with Blur Background on.
    private static let blurSpacesKey = "blurSpaces"
    private static let switcherBlurKey = "switcherBlurApps"
    private static let blurGrayscaleKey = "blurGrayscale"
    private static let blurRadiusKey = "blurRadius"
    private let blur = BackgroundBlur()
    /// ⌘ tapped, then held again: B (⌘⌘B), anywhere, turns the blur on and off; + and - (⌘⌘+, ⌘⌘-) change the blur
    /// amount.
    private let commandDoubleTap = CommandDoubleTap()
    /// ⌘B, and ⌘ plus the main keyboard's and the keypad's + and - keys, registered only while ⌘ is held after a ⌘
    /// tap, so apps keep them otherwise.
    private var blurHotKeys: [HotKey] = []
    private static let blurAmountStep = 4.0
    /// The last ⌘⌘+ or ⌘⌘- press: whether it was +, and when. The same key pressed again within
    /// `blurDoublePressInterval` sets the blur amount to its maximum or minimum.
    private var lastBlurAmountPress: (isIncrease: Bool, at: Date)?
    /// Time between two presses of + or - that sets the blur amount to its maximum or minimum.
    private static let blurDoublePressInterval: TimeInterval = 0.3
    private weak var blurSlider: NSSlider?
    /// ⌘⌘B, ⌘⌘+, ⌘⌘- and ⌥⇥ are ignored while the menu is open. Derived from the menu being attached to the status
    /// item, which happens only for the length of the click that shows it, so no flag can be left set.
    private var isMenuOpen: Bool { statusItem.menu != nil }
    /// Width to height of preview snapshots.
    private static let previewAspect = 0.625
    private static let switcherPreviewSizes: [(String, Double)] = [("S", 240), ("M", 320), ("L", 400), ("XL", 480)]
    private static let othersScales: [(String, Double)] = [("40%", 0.4), ("60%", 0.6), ("80%", 0.8), ("Same", 1)]
    private static let appsPerRowChoices: [(String, Double)] = [("Fit", 0), ("5", 5), ("8", 8), ("10", 10), ("12", 12), ("16", 16)]
    private static let dockPreviewSizes: [(String, Double)] = [("S", 160), ("M", 220), ("L", 300), ("XL", 380)]

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Self.enabledKey: true, Self.showWindowlessKey: false, Self.dockPreviewsKey: true,
                                                  Self.switcherPreviewsKey: false, Self.switcherPreviewWidthKey: 320.0,
                                                  Self.switcherOthersScaleKey: 0.6, Self.dockPreviewWidthKey: 220.0,
                                                  Self.appsPerRowKey: 0.0, Self.eachWindowKey: true,
                                                  Self.blurRadiusKey: 20.0,
                                                  Self.switcherBlurKey: true, Self.blurGrayscaleKey: false])
        UserDefaults.standard.removeObject(forKey: Self.legacyBlurDesktopKey)
        applySizeSettings()
        controller.showsAppsWithoutWindows = UserDefaults.standard.bool(forKey: Self.showWindowlessKey)
        controller.showsPreviews = UserDefaults.standard.bool(forKey: Self.switcherPreviewsKey)
        controller.showsEachWindow = UserDefaults.standard.bool(forKey: Self.eachWindowKey)
        blur.radius = UserDefaults.standard.double(forKey: Self.blurRadiusKey)
        controller.blur.radius = blur.radius
        controller.blursApps = UserDefaults.standard.bool(forKey: Self.switcherBlurKey)
        blur.isGrayscale = UserDefaults.standard.bool(forKey: Self.blurGrayscaleKey)
        controller.blur.isGrayscale = blur.isGrayscale
        if UserDefaults.standard.object(forKey: Self.blurSpacesKey) == nil {
            // Blur that was on everywhere is turned on for each existing desktop.
            let wasOn = UserDefaults.standard.bool(forKey: Self.legacyBlurKey)
            UserDefaults.standard.set(wasOn ? WindowScanner.allSpaces() : [], forKey: Self.blurSpacesKey)
            UserDefaults.standard.removeObject(forKey: Self.legacyBlurKey)
        }
        blur.enabledSpaces = Set(UserDefaults.standard.stringArray(forKey: Self.blurSpacesKey) ?? [])
        commandDoubleTap.onHoldStart = { [weak self] in self?.registerBlurHotKeys() }
        commandDoubleTap.onHoldEnd = { [weak self] in self?.blurHotKeys = [] }
        dockPreview.isEnabled = UserDefaults.standard.bool(forKey: Self.dockPreviewsKey)
        if dockPreview.isEnabled || controller.showsPreviews { requestScreenRecording() }
        eventTap.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        tracker.start()
        setUpStatusItem()
        browserHotKey = HotKey(keyCode: kVK_Tab, modifiers: optionKey, onRelease: { [weak self] in
            self?.stopBrowserRepeat()
        }) { [weak self] in
            guard let self, !self.isMenuOpen else { return }
            if self.browser.isVisible { self.browser.selectNextEntry() } else { self.showBrowser() }
            self.startBrowserRepeat()
        }
        launcherHotKey = HotKey(keyCode: kVK_Escape, modifiers: cmdKey) { [weak self] in
            guard let self, !self.isMenuOpen else { return }
            if self.launcher.isVisible {
                self.launcher.dismiss()
            } else {
                self.browser.dismiss()
                self.launcher.show()
            }
        }
        let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        log.info("Accessibility trusted: \(trusted)")
        startEventTap()
    }

    /// The tap can only be created once Accessibility access is granted, so keep retrying until then.
    private func startEventTap() {
        if eventTap.start() {
            retryTimer?.invalidate()
            retryTimer = nil
            log.info("Event tap installed")
            dockPreview.accessibilityDidBecomeAvailable()
            commandDoubleTap.start()
            return
        }
        guard retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.startEventTap()
        }
    }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "AppSwitcher")
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        settingsMenu.delegate = self
        settingsMenu.autoenablesItems = false
        browser.onChoose = { [weak self] entry, tab in
            if let tab, let window = entry.window {
                AppWindows.focus(window, of: entry.app, tab: tab)
            } else {
                self?.controller.open(entry)
            }
        }
        updateStatusIcon()
    }

    /// The menu is attached only while it is shown, so the button's action, not the menu, gets the next click.
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isSettings = event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true
        guard isSettings else {
            // The click that closed the panel, by taking key from it, does not reopen it.
            if launcher.isVisible {
                launcher.dismiss()
            } else if Date().timeIntervalSince(launcher.closedAt) > 0.3 {
                browser.dismiss()
                launcher.show()
            }
            return
        }
        browser.dismiss()
        launcher.dismiss()
        statusItem.menu = settingsMenu
        sender.performClick(nil)
        statusItem.menu = nil
    }

    private func applySizeSettings() {
        let defaults = UserDefaults.standard
        let width = defaults.double(forKey: Self.switcherPreviewWidthKey)
        SwitcherPanel.previewSize = CGSize(width: width, height: width * Self.previewAspect)
        SwitcherPanel.previewScale = defaults.double(forKey: Self.switcherOthersScaleKey)
        SwitcherPanel.appsPerRow = Int(defaults.double(forKey: Self.appsPerRowKey))
        let dockWidth = defaults.double(forKey: Self.dockPreviewWidthKey)
        DockPreviewPanel.thumbnailSize = CGSize(width: dockWidth, height: (dockWidth * Self.previewAspect).rounded())
    }

    private func showBrowser() {
        browser.show(entries: controller.currentEntries())
    }

    // MARK: - Menu

    /// Also detached after the click that showed it returns.
    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
        if quitsAfterMenuCloses {
            // Gives the menu's closing time to reach the system before exiting.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
        }
    }

    /// Quitting while the menu is open leaves the Dock thinking a menu is still showing, and it stops sliding in, so the
    /// menu closes first.
    @objc private func quitFromMenu() {
        quitsAfterMenuCloses = true
        statusItem.menu?.cancelTracking()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        buildMenu(menu)
    }

    /// Rebuilds the open menu after a control in it changed something. Deferred, so the clicked control finishes
    /// handling its event before it is removed.
    private func rebuildOpenMenu() {
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            guard let self, self.isMenuOpen else { return }
            self.buildMenu(self.settingsMenu)
        }
    }

    private func buildMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(MenuLayout.item(headerView()))
        menu.addItem(MenuLayout.item(SectionLabel("⌘⇥ Switcher")))
        menu.addItem(MenuLayout.item(switcherCard()))
        menu.addItem(MenuLayout.item(SectionLabel("Dock")))
        menu.addItem(MenuLayout.item(dockCard()))
        menu.addItem(MenuLayout.item(SectionLabel("Blur")))
        menu.addItem(MenuLayout.item(blurCard()))
        if let permissions = permissionsRow() {
            menu.addItem(.separator())
            menu.addItem(MenuLayout.item(permissions))
        }
        menu.addItem(.separator())
        menu.addItem(MenuLayout.item(footerRow()))
        // Not shown; keeps ⌘Q working while the menu is open.
        let quit = NSMenuItem(title: "Quit AppSwitcher", action: #selector(quitFromMenu), keyEquivalent: "q")
        quit.target = self
        quit.isHidden = true
        quit.allowsKeyEquivalentWhenHidden = true
        menu.addItem(quit)
    }

    private func headerView() -> MenuHeaderView {
        let installed = eventTap.isInstalled
        let detail = !installed ? "Waiting for Accessibility access"
            : eventTap.isEnabled ? "Handling ⌘⇥" : "⌘⇥ opens the built-in switcher"
        return MenuHeaderView(title: "AppSwitcher", detail: detail, isActive: installed && eventTap.isEnabled)
    }

    private func switcherCard() -> Card {
        let enabled = toggleRow("command", .systemBlue, "⌘⇥ Switcher",
                                on: "Only apps with windows", off: "Built-in switcher", isOn: eventTap.isEnabled) {
            $0.toggleEnabled()
        }
        let eachWindow = toggleRow("macwindow.on.rectangle", .systemIndigo, "Each Window Separately",
                                   on: "Every window is its own entry", off: "One entry per app",
                                   isOn: controller.showsEachWindow) { $0.toggleEachWindow() }
        let windowless = toggleRow("app.dashed", .systemGray, "Apps Without Windows",
                                   on: "Shown faded; opens a new window", off: "Left out",
                                   isOn: controller.showsAppsWithoutWindows) { $0.toggleShowWindowless() }
        let previews = toggleRow("photo.on.rectangle", .systemPurple, "Window Previews",
                                 on: "Snapshot of each front window", off: "App icons",
                                 isOn: controller.showsPreviews) { $0.toggleSwitcherPreviews() }
        let showsPreviews = controller.showsPreviews
        return Card(rows: [enabled, eachWindow, windowless, previews], sections: [
            .init(title: "Selected Preview", chips: chips(Self.switcherPreviewSizes, key: Self.switcherPreviewWidthKey,
                                                         color: .systemPurple), isEnabled: showsPreviews),
            .init(title: "Other Previews", chips: chips(Self.othersScales, key: Self.switcherOthersScaleKey,
                                                       color: .systemPurple), isEnabled: showsPreviews),
            .init(title: "Apps per Row", chips: chips(Self.appsPerRowChoices, key: Self.appsPerRowKey, color: .systemBlue)),
        ])
    }

    private func dockCard() -> Card {
        let previews = toggleRow("dock.rectangle", .systemBlue, "Dock Previews",
                                 on: "Windows of the app under the pointer", off: "Off",
                                 isOn: dockPreview.isEnabled) { $0.toggleDockPreviews() }
        return Card(rows: [previews], sections: [
            .init(title: "Preview Size", chips: chips(Self.dockPreviewSizes, key: Self.dockPreviewWidthKey, color: .systemBlue),
                  isEnabled: dockPreview.isEnabled),
        ])
    }

    private func blurCard() -> Card {
        let isOnHere = WindowScanner.activeSpace().map(blur.enabledSpaces.contains) == true
        let background = toggleRow("drop.halffull", .systemTeal, "Blur Background",
                                   on: "Behind the front app, this desktop · ⌘⌘B",
                                   off: "Off on this desktop · ⌘⌘B", isOn: isOnHere) { $0.toggleBlur() }
        let switcher = toggleRow("rectangle.on.rectangle", .systemTeal, "Blur Behind ⌘⇥ Switcher",
                                 on: "While the switcher is open", off: "Off", isOn: controller.blursApps) {
            $0.toggleSwitcherBlur()
        }
        let color = [("Color", false), ("Grayscale", true)].map { title, grayscale in
            let chip = Chip(title: title, color: .systemTeal, isSelected: blur.isGrayscale == grayscale,
                            accessibilityLabel: title)
            chip.onClick = { [weak self] in
                guard let self, self.blur.isGrayscale != grayscale else { return }
                self.toggleGrayscale()
                self.rebuildOpenMenu()
            }
            return chip
        }
        return Card(rows: [background, switcher], sections: [
            .init(title: "Amount", control: blurSliderView()),
            .init(title: "Blurred Apps", chips: color),
        ])
    }

    /// Shown while Accessibility or Screen Recording access is missing.
    private func permissionsRow() -> FooterRow? {
        var buttons: [PillButton] = []
        if !eventTap.isInstalled {
            let button = PillButton(title: "Accessibility…", symbol: "exclamationmark.triangle.fill")
            button.onClick = { [weak self] in self?.closeMenu { self?.openAccessibilitySettings() } }
            buttons.append(button)
        }
        if (dockPreview.isEnabled || controller.showsPreviews) && !CGPreflightScreenCaptureAccess() {
            let button = PillButton(title: "Screen Recording…", symbol: "record.circle")
            button.onClick = { [weak self] in self?.closeMenu { self?.openScreenRecordingSettings() } }
            buttons.append(button)
        }
        return buttons.isEmpty ? nil : FooterRow(toggle: nil, buttons: buttons)
    }

    private func footerRow() -> FooterRow {
        let login = SwitchButton(title: "Launch at Login", isOn: SMAppService.mainApp.status == .enabled)
        login.onClick = { [weak self] in
            self?.toggleLaunchAtLogin()
            self?.rebuildOpenMenu()
        }
        let quit = PillButton(title: "Quit", symbol: "power")
        quit.onClick = { [weak self] in self?.quitFromMenu() }
        return FooterRow(toggle: login, buttons: [quit])
    }

    /// A switch row whose subtitle says what on or off means; `toggle` runs on click, then the menu is rebuilt.
    private func toggleRow(_ symbol: String, _ color: NSColor, _ title: String, on: String, off: String, isOn: Bool,
                           toggle: @escaping (AppDelegate) -> Void) -> ToggleRow {
        let row = ToggleRow(symbol: symbol, color: color, title: title, subtitle: isOn ? on : off, isOn: isOn)
        row.onClick = { [weak self] in
            guard let self else { return }
            toggle(self)
            self.rebuildOpenMenu()
        }
        return row
    }

    /// Chips choosing one value for `key`.
    private func chips(_ options: [(String, Double)], key: String, color: NSColor) -> [Chip] {
        let current = UserDefaults.standard.double(forKey: key)
        return options.map { title, value in
            let chip = Chip(title: title, color: color, isSelected: current == value, accessibilityLabel: title)
            chip.onClick = { [weak self] in
                UserDefaults.standard.set(value, forKey: key)
                self?.applySizeSettings()
                self?.rebuildOpenMenu()
            }
            return chip
        }
    }

    /// Closes the menu, then runs `action` (e.g. one that shows another app).
    private func closeMenu(then action: @escaping () -> Void) {
        settingsMenu.cancelTracking()
        DispatchQueue.main.async(execute: action)
    }

    /// Slider for the blur amount, with less and more blur at its ends; sets both blurs. Changes apply while dragging.
    private func blurSliderView() -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: Chip.height))
        let slider = NSSlider(value: blur.radius, minValue: BackgroundBlur.radiusRange.lowerBound,
                              maxValue: BackgroundBlur.radiusRange.upperBound, target: self, action: #selector(blurRadiusChanged(_:)))
        slider.isContinuous = true
        slider.controlSize = .small
        let low = NSImageView(image: NSImage(systemSymbolName: "circle", accessibilityDescription: "Less blur")!)
        let high = NSImageView(image: NSImage(systemSymbolName: "circle.dotted.and.circle", accessibilityDescription: "More blur")!)
        for end in [low, high] {
            end.symbolConfiguration = .init(pointSize: 11, weight: .medium)
            end.contentTintColor = .secondaryLabelColor
        }
        let endWidth: CGFloat = 16
        low.frame = NSRect(x: 0, y: 3, width: endWidth, height: 16)
        high.frame = NSRect(x: view.frame.width - endWidth, y: 3, width: endWidth, height: 16)
        high.autoresizingMask = [.minXMargin]
        slider.frame = NSRect(x: endWidth + 6, y: 1, width: view.frame.width - 2 * endWidth - 12, height: 20)
        slider.autoresizingMask = [.width]
        [low, slider, high].forEach(view.addSubview)
        blurSlider = slider
        return view
    }

    @objc private func blurRadiusChanged(_ sender: NSSlider) {
        setBlurRadius(sender.doubleValue)
    }

    private func setBlurRadius(_ radius: Double) {
        blur.radius = radius
        controller.blur.radius = radius
        blurSlider?.doubleValue = radius
        UserDefaults.standard.set(radius, forKey: Self.blurRadiusKey)
    }

    /// After the system's key-repeat delay, moves the browser selection down at the key-repeat rate until ⌥⇥ is
    /// released or the browser closes.
    private func startBrowserRepeat() {
        stopBrowserRepeat()
        browserRepeat = Timer.scheduledTimer(withTimeInterval: NSEvent.keyRepeatDelay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.browserRepeat = Timer.scheduledTimer(withTimeInterval: NSEvent.keyRepeatInterval, repeats: true) { [weak self] _ in
                guard let self else { return }
                guard self.browser.isVisible else { return self.stopBrowserRepeat() }
                self.browser.moveSelection(1)
            }
        }
    }

    private func stopBrowserRepeat() {
        browserRepeat?.invalidate()
        browserRepeat = nil
    }

    private func registerBlurHotKeys() {
        let toggle = HotKey(keyCode: kVK_ANSI_B, modifiers: cmdKey) { [weak self] in
            guard let self, !self.isMenuOpen else { return }
            self.toggleBlur()
        }
        let keys = [(kVK_ANSI_Equal, 1.0), (kVK_ANSI_KeypadPlus, 1.0), (kVK_ANSI_Minus, -1.0), (kVK_ANSI_KeypadMinus, -1.0)]
        // + on the main keyboard is typed with or without ⇧.
        let amount = keys.flatMap { code, sign in
            [cmdKey, cmdKey | shiftKey].map { modifiers in
                HotKey(keyCode: code, modifiers: modifiers) { [weak self] in
                    guard let self, !self.isMenuOpen else { return }
                    self.changeBlurAmount(by: sign * Self.blurAmountStep)
                }
            }
        }
        blurHotKeys = [toggle] + amount
    }

    /// Also turns the blur on for the current desktop, so the change is visible.
    private func changeBlurAmount(by delta: Double) {
        let range = BackgroundBlur.radiusRange
        let isIncrease = delta > 0
        let now = Date()
        if let last = lastBlurAmountPress, last.isIncrease == isIncrease,
           now.timeIntervalSince(last.at) <= Self.blurDoublePressInterval {
            setBlurRadius(isIncrease ? range.upperBound : range.lowerBound)
        } else {
            setBlurRadius(min(max(blur.radius + delta, range.lowerBound), range.upperBound))
        }
        lastBlurAmountPress = (isIncrease, now)
        if let space = WindowScanner.activeSpace(), !blur.enabledSpaces.contains(space) { toggleBlur() }
    }

    @objc private func toggleGrayscale() {
        blur.isGrayscale.toggle()
        controller.blur.isGrayscale = blur.isGrayscale
        UserDefaults.standard.set(blur.isGrayscale, forKey: Self.blurGrayscaleKey)
    }

    @objc private func toggleSwitcherBlur() {
        controller.blursApps.toggle()
        UserDefaults.standard.set(controller.blursApps, forKey: Self.switcherBlurKey)
    }

    /// Turns Blur Background on or off for the current desktop.
    @objc private func toggleBlur() {
        guard let space = WindowScanner.activeSpace() else { return }
        if blur.enabledSpaces.contains(space) { blur.enabledSpaces.remove(space) } else { blur.enabledSpaces.insert(space) }
        // Desktops that no longer exist are dropped.
        let existing = Set(WindowScanner.allSpaces())
        UserDefaults.standard.set(blur.enabledSpaces.filter(existing.contains).sorted(), forKey: Self.blurSpacesKey)
    }

    private func updateStatusIcon() {
        statusItem.button?.appearsDisabled = !eventTap.isEnabled && !dockPreview.isEnabled
    }

    @objc private func toggleEnabled() {
        eventTap.isEnabled.toggle()
        UserDefaults.standard.set(eventTap.isEnabled, forKey: Self.enabledKey)
        log.info("Enabled: \(self.eventTap.isEnabled)")
        updateStatusIcon()
    }

    @objc private func toggleShowWindowless() {
        controller.showsAppsWithoutWindows.toggle()
        UserDefaults.standard.set(controller.showsAppsWithoutWindows, forKey: Self.showWindowlessKey)
    }

    @objc private func toggleEachWindow() {
        controller.showsEachWindow.toggle()
        UserDefaults.standard.set(controller.showsEachWindow, forKey: Self.eachWindowKey)
    }

    @objc private func toggleSwitcherPreviews() {
        controller.showsPreviews.toggle()
        UserDefaults.standard.set(controller.showsPreviews, forKey: Self.switcherPreviewsKey)
        if controller.showsPreviews { requestScreenRecording() }
    }

    @objc private func toggleDockPreviews() {
        dockPreview.isEnabled.toggle()
        UserDefaults.standard.set(dockPreview.isEnabled, forKey: Self.dockPreviewsKey)
        log.info("Dock previews: \(self.dockPreview.isEnabled)")
        if dockPreview.isEnabled { requestScreenRecording() }
        updateStatusIcon()
    }

    /// Window snapshots need Screen Recording access; without it previews show app icons in their place.
    /// macOS asks only the first time; later the menu links to the setting.
    private func requestScreenRecording() {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
    }

    @objc private func openScreenRecordingSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    @objc private func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            log.error("Launch at login toggle failed: \(error.localizedDescription)")
            NSAlert(error: error).runModal()
        }
    }
}
