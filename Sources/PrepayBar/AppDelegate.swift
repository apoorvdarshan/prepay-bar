import AppKit
import PrepayCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let store = Store()
    private var statusItem: NSStatusItem!
    /// Set while the menu is open.
    private var summary: SummaryView?
    private var window: NSWindow?
    private var tabs: MainWindow?
    private var swap: Task<Void, Never>?
    private var timer: Timer?
    private var timerMinutes = 0

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(store.preferences.showInDock ? .regular : .accessory)
        NSApp.mainMenu = makeMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.notifier.start()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "PrepayBar"
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.imagePosition = .imageLeading

        store.onChange = { [weak self] in self?.update() }
        update()
        // Takes over from the copy that started this one, now that the balance is showing.
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "") where other != .current {
            other.terminate()
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        // Stay out of the way when macOS starts the app at login.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let quiet = atLogin || CommandLine.arguments.contains("--quiet")
        if !quiet, store.preferences.showInDock || store.preferences.selection == nil { showWindow(.balance) }
        Task {
            // A swapped-in copy already has the reading the last one just made.
            if !CommandLine.arguments.contains("--quiet") || !store.isFresh { await store.refresh() }
            // Ask once there is something to be notified about, not on a blank first screen.
            if store.balance != nil, store.preferences.alertsOn { await store.notifier.requestPermission() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWindow(.balance) }
        return true
    }

    // MARK: Menu bar and Dock

    private func update() {
        summary?.reload()
        tabs?.reload()
        let preferences = store.preferences
        let low = store.isLow
        let button = statusItem.button!
        let stale = store.error != nil
        let title = preferences.menuBarStyle == .duck ? "" : store.balance?.compact() ?? ""
        if store.snapshot == nil, stale {
            button.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Balance unavailable")
        } else if preferences.menuBarStyle == .balance, !title.isEmpty {
            button.image = nil
        } else {
            // Also stands in until the first balance arrives, so the item never vanishes.
            button.image = Artwork.menuBarDuck(color: low ? .systemRed : nil)
        }
        button.attributedTitle = NSAttributedString(string: button.image == nil || title.isEmpty ? title : " " + title, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: low ? .semibold : .regular),
            .foregroundColor: low ? NSColor.systemRed : .labelColor,
        ])
        button.appearsDisabled = stale && store.snapshot != nil
        button.toolTip = store.error?.errorDescription ?? store.balance.map { "Gemini API credit: \($0.formatted())" }
        button.setAccessibilityLabel(store.balance.map { "Gemini API credit \($0.formatted())" } ?? "Prepay Bar")

        let badge = preferences.dockBadge == .always || (preferences.dockBadge == .whenLow && low)
        NSApp.dockTile.badgeLabel = badge ? store.balance?.compact() : nil

        let policy: NSApplication.ActivationPolicy = preferences.showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            // Switching to a menu bar app hides its windows, which looks like a crash.
            if window?.isVisible == true { DispatchQueue.main.async { self.showWindow(nil) } }
        }
        if timerMinutes != preferences.refreshMinutes { schedule(preferences.refreshMinutes) }
    }

    private func schedule(_ minutes: Int) {
        timerMinutes = minutes
        timer?.invalidate()
        let timer = Timer(timeInterval: Double(minutes) * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.store.refresh() }
        }
        timer.tolerance = Double(minutes) * 6
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func didWake() {
        Task {
            // Give Wi-Fi a moment to reconnect.
            try? await Task.sleep(for: .seconds(8))
            await store.refresh()
        }
    }

    // MARK: Menu bar menu

    static let menuWidth: CGFloat = 270
    static let menuInset: CGFloat = 14

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let view = SummaryView(store: store, width: Self.menuWidth, inset: Self.menuInset, showsProblem: true)
        summary = view
        let top = NSMenuItem()
        top.view = view
        menu.addItem(top)
        menu.addItem(.separator())
        func add(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
            return item
        }
        switch store.error {
        case .needsFullDiskAccess:
            _ = add("Open Full Disk Access…", #selector(openFullDiskAccess))
            _ = add("Relaunch Prepay Bar", #selector(relaunchNow))
            menu.addItem(.separator())
        case .signedOut:
            _ = add("Open AI Studio…", #selector(buyCredits))
            menu.addItem(.separator())
        default: break
        }
        _ = add("Buy Credits…", #selector(buyCredits))
        let refresh = add("Refresh", #selector(refreshNow), "r")
        refresh.isEnabled = !store.isRefreshing
        refresh.toolTip = store.snapshot.map { "Updated \($0.date.formatted(.relative(presentation: .named)))" }
        menu.addItem(.separator())
        _ = add("Alerts…", #selector(showAlerts))
        _ = add("Settings…", #selector(showSettings), ",")
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Prepay Bar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func menuWillOpen(_ menu: NSMenu) {
        swap?.cancel()
        if !store.isFresh { Task { await store.refresh() } }
    }

    func menuDidClose(_ menu: NSMenu) {
        summary = nil
        swapForFreshCopy(after: 60)
    }

    // MARK: Window and menus

    private func showWindow(_ tab: Store.Tab?) {
        swap?.cancel()
        if window == nil {
            let tabs = MainWindow(store: store)
            let window = NSWindow(contentViewController: tabs)
            window.toolbarStyle = .preference
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            tabs.reload()
            window.center()
            window.setFrameAutosaveName("main")
            self.tabs = tabs
            self.window = window
        }
        if let tab { tabs?.show(tab) }
        tabs?.reload()
        // From the menu bar this app is not the active one, and a plain `activate()` can be turned
        // down: the window then opened behind other windows, as if the click had done nothing.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        // Saves an amount that is still being typed.
        window?.makeFirstResponder(nil)
        window = nil
        tabs = nil
        swapForFreshCopy(after: 1)
    }

    /// macOS never unloads the interface code that a menu or window brings in. A fresh
    /// copy of the app starts without it, and this app spends nearly all of its life as
    /// a number in the menu bar.
    private func swapForFreshCopy(after seconds: Double) {
        swap?.cancel()
        swap = Task {
            repeat { try? await Task.sleep(for: .seconds(seconds)) } while store.isRefreshing && !Task.isCancelled
            guard !Task.isCancelled, window == nil, summary == nil, !store.preferences.showInDock else { return }
            Self.relaunch(quietly: true)
        }
    }

    @objc private func buyCredits() { store.openBilling() }
    @objc private func openFullDiskAccess() { Self.openFullDiskAccess() }
    @objc private func relaunchNow() { Self.relaunch(quietly: true) }
    @objc private func showAlerts() { showWindow(.alerts) }
    @objc private func showBalance() { showWindow(.balance) }
    @objc private func showSettings() { showWindow(.settings) }
    @objc private func refreshNow() { Task { await store.refresh(userInitiated: true) } }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
            if title == "Window" { NSApp.windowsMenu = menu }
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            return item
        }
        add("Prepay Bar", [
            item("About Prepay Bar", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            item("Settings…", #selector(showSettings), ",", target: self), .separator(),
            item("Hide Prepay Bar", #selector(NSApplication.hide(_:)), "h"),
            item("Quit Prepay Bar", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("Window", [
            item("Balance", #selector(showBalance), "1", target: self),
            item("Refresh", #selector(refreshNow), "r", target: self), .separator(),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        return main
    }

    static func openFullDiskAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    /// Full Disk Access also only applies to a fresh process.
    static func relaunch(quietly: Bool) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = !quietly
        configuration.arguments = quietly ? ["--quiet"] : []
        // The new copy closes this one once it is ready, so a failed start changes nothing.
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
    }
}
