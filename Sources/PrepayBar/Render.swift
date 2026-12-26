import AppKit
import PrepayCore

/// `--render <folder>` draws the app with invented numbers, without showing a window.
@MainActor
enum Render {
    static func run(to folder: URL) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            save(menu(sample()), folder, "menu" + suffix, dark)
            for tab in Store.Tab.allCases {
                save(MainWindow.pane(tab, sample()).view, folder, "window-\(tab.rawValue.lowercased())" + suffix, dark)
            }
        }
        let rates = Rates(date: Date(), perDollar: ["USD": 1, "INR": 80, "EUR": 0.9])
        for tab in Store.Tab.allCases {
            save(MainWindow.pane(tab, sample(shownIn: "EUR", rates: rates)).view, folder, "converted-\(tab.rawValue.lowercased())", true)
        }
        save(menu(sample(shownIn: "EUR", rates: rates)), folder, "menu-converted", true)
        save(menu(sample(balance: 38.2)), folder, "menu-low", true)
        save(menu(sample(currency: "USD", balance: 12.4, topUp: 25, thresholds: [5], scale: 0.02, error: .signedOut("Chrome · Personal"))),
             folder, "menu-problem", false)
        save(menu(sample(currency: "INR", balance: nil)), folder, "menu-postpay", false)
        for low in [false, true] {
            let duck = NSImage(size: NSSize(width: 21, height: 21), flipped: false) { _ in
                Artwork.menuBarDuck(color: low ? .systemRed : nil).draw(in: NSRect(x: 0, y: 2.5, width: 21, height: 16))
                return true
            }
            write(bitmap(duck, pixels: 42), folder, low ? "duck-low" : "duck")
        }
        for size in [16, 32, 64, 128, 256, 512, 1024] {
            write(bitmap(Artwork.appIcon(size: CGFloat(size)), pixels: size), folder, "icon-\(size)")
        }
    }

    static func sample(currency: String = "INR", balance: Decimal? = Decimal(string: "640.25"), topUp: Decimal = 1000,
                       thresholds: [Decimal] = [200, 50], scale: Double = 1, error: PrepayError? = nil,
                       shownIn: String? = nil, rates: Rates? = nil) -> Store {
        let account = BillingAccount(resource: "billingAccounts/000000-000000-000000", name: "My Billing Account", currency: currency)
        let selection = Selection(profileID: BrowserProfile.installed().first?.id ?? "Chrome/Default",
                                  user: GoogleAccount(index: 0, email: "you@example.com"), account: account)
        let amounts: [Double] = [12, 18, 9, 22, 31, 27, 14, 11, 19, 36, 42, 38, 24, 16, 21, 29, 33, 47, 52, 40, 22, 18, 26, 61, 74, 55, 48, 39, 44, 20]
        let today = PageParser.pacific.startOfDay(for: Date())
        let days = amounts.enumerated().map { index, amount in
            DailySpend(day: PageParser.pacific.date(byAdding: .day, value: index - amounts.count + 1, to: today)!, amount: amount * scale)
        }
        var preferences = Preferences()
        preferences.selection = selection
        preferences.thresholds = [account.id: thresholds]
        let page = PortalPage(balance: balance.map { Money($0, currency) }, lastTopUp: balance == nil ? nil : Money(topUp, currency),
                              lastTopUpDate: "Dec 12", autoReload: balance == nil ? nil : false)
        preferences.currency = shownIn
        let store = Store(sample: Snapshot(selection: selection, page: page, spend: SpendReport(total: nil, days: days), date: Date()),
                     preferences: preferences, rates: rates, error: error)
        store.pick(currency: shownIn)
        return store
    }

    private static func menu(_ store: Store) -> NSView {
        SummaryView(store: store, width: AppDelegate.menuWidth, inset: AppDelegate.menuInset, showsProblem: true)
    }

    private static func save(_ host: NSView, _ folder: URL, _ name: String, _ dark: Bool) {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let drawn = host.frame.size
        window.contentView = host
        window.setContentSize(host is SummaryView ? drawn : host.fittingSize)
        // Controls need a few turns of the run loop to lay out.
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let size = host.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        write(bitmap, folder, name)
    }

    private static func bitmap(_ image: NSImage, pixels: Int) -> NSBitmapImageRep {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    private static func write(_ bitmap: NSBitmapImageRep, _ folder: URL, _ name: String) {
        try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
    }
}
