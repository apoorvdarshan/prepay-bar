import AppKit
import PrepayCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private let store = Store()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var window: NSWindow?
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
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.imagePosition = .imageLeading
        popover.behavior = .transient
        popover.delegate = self

        store.onChange = { [weak self] in self?.update() }
        update()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        // Stay out of the way when macOS starts the app at login.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin, store.preferences.showInDock || store.preferences.selection == nil { showWindow(.balance) }
        Task {
            await store.refresh()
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
        let preferences = store.preferences
        let low = store.isLow
        let button = statusItem.button!
        let stale = store.error != nil
        let title = preferences.menuBarStyle == .coin ? "" : store.balance?.compact() ?? ""
        if store.snapshot == nil, stale {
            button.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Balance unavailable")
        } else if preferences.menuBarStyle == .balance, !title.isEmpty {
            button.image = nil
        } else {
            // Also stands in until the first balance arrives, so the item never vanishes.
            button.image = Artwork.menuBarCoin(level: store.level ?? 0, color: low ? .systemRed : nil)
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

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown { return popover.performClose(nil) }
        popover.contentViewController = NSHostingController(rootView: PopoverView(store: store) { [weak self] tab in
            self?.popover.performClose(nil)
            self?.showWindow(tab)
        })
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        if store.snapshot.map({ Date().timeIntervalSince($0.date) > 60 }) ?? true { Task { await store.refresh() } }
    }

    // MARK: Window and menus

    private func showWindow(_ tab: Store.Tab?) {
        if let tab { store.tab = tab }
        if window == nil {
            let host = NSHostingController(rootView: WindowView(store: store))
            host.sceneBridgingOptions = [.toolbars]
            let window = NSWindow(contentViewController: host)
            window.title = "Prepay Bar"
            window.titleVisibility = .hidden
            window.toolbarStyle = .unified
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("main")
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    // Closed views are thrown away rather than hidden, since this app spends nearly all
    // of its life as a number in the menu bar.
    func windowWillClose(_ notification: Notification) {
        window = nil
        releaseMemory()
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        releaseMemory()
    }

    private func releaseMemory() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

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
            item("Refresh", #selector(refreshNow), "", target: self), .separator(),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        return main
    }

    /// Full Disk Access only applies to a fresh process.
    static func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}
