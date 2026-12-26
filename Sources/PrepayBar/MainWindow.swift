import AppKit
import PrepayCore

/// Balance, Alerts and Settings, as tabs in the window's toolbar.
final class MainWindow: NSTabViewController {
    private let store: Store

    init(store: Store) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        transitionOptions = []
        for tab in Store.Tab.allCases {
            let item = NSTabViewItem(viewController: Self.pane(tab, store))
            item.label = tab.rawValue
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)
            addTabViewItem(item)
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    static func pane(_ tab: Store.Tab, _ store: Store) -> Pane {
        let pane: Pane = switch tab {
        case .balance: BalancePane(store: store)
        case .alerts: AlertsPane(store: store)
        case .settings: SettingsPane(store: store)
        }
        pane.title = tab.rawValue
        return pane
    }

    func show(_ tab: Store.Tab) { selectedTabViewItemIndex = Store.Tab.allCases.firstIndex(of: tab)! }

    /// Call after the store changed.
    func reload() {
        guard isViewLoaded, tabViewItems.indices.contains(selectedTabViewItemIndex),
              let pane = tabViewItems[selectedTabViewItemIndex].viewController as? Pane else { return }
        pane.reload()
        fit(pane)
    }

    override func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        // Saves an amount that is still being typed.
        view.window?.makeFirstResponder(nil)
        super.tabView(tabView, willSelect: tabViewItem)
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        reload()
    }

    /// Each tab is as tall as its content. The top edge stays where it is.
    private func fit(_ pane: Pane) {
        guard let window = view.window else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: pane.view.fittingSize))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        if frame != window.frame { window.setFrame(frame, display: true) }
        window.title = pane.title ?? "Prepay Bar"
    }
}

class Pane: NSViewController {
    static let width: CGFloat = 400
    let store: Store
    private let stack = NSStackView()
    private var shownState: [AnyHashable]?

    init(store: Store) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        view = stack
        reload()
    }

    /// Rebuilds the controls only when something they show has changed, so a refresh in
    /// the background never interrupts typing or dragging.
    func reload() {
        let state = state
        guard state != shownState else { return }
        shownState = state
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for part in parts() {
            stack.addArrangedSubview(part)
            part.widthAnchor.constraint(equalToConstant: Self.width - 40).isActive = true
        }
    }

    var state: [AnyHashable] { [] }
    func parts() -> [NSView] { [] }
}

final class BalancePane: Pane {
    private lazy var summary = SummaryView(store: store, width: Self.width - 40, chartHeight: 130, showsProblem: true, showsDetails: true)

    override var state: [AnyHashable] { [store.error?.errorDescription, store.isRefreshing] }

    override func reload() {
        super.reload()
        summary.reload()
    }

    override func parts() -> [NSView] {
        var parts: [NSView] = [summary]
        switch store.error {
        case .needsFullDiskAccess:
            parts.append(Make.line([
                Make.button("Open Full Disk Access…") { AppDelegate.openFullDiskAccess() },
                Make.button("Relaunch") { AppDelegate.relaunch(quietly: false) }, NSView(),
            ]))
        case .signedOut:
            parts.append(Make.line([Make.button("Open AI Studio…") { [store] in store.openBilling() }, NSView()]))
        default: break
        }
        let refresh = Make.button("Refresh") { [store] in Task { await store.refresh(userInitiated: true) } }
        refresh.isEnabled = !store.isRefreshing
        parts.append(Make.line([Make.button("Buy Credits…") { [store] in store.openBilling() }, refresh, NSView()]))
        return parts
    }
}

final class AlertsPane: Pane {
    private var denied = false
    private var testResult: String?
    private var rows: [AlertRow] = []

    override var state: [AnyHashable] {
        [store.preferences.alertsOn, store.preferences.notifyTopUp, store.preferences.selection, store.thresholds,
         store.currency, denied, testResult]
    }

    override func reload() {
        super.reload()
        rows.forEach { $0.updateHint() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Also when coming back from System Settings, where it may just have been turned on.
        NotificationCenter.default.addObserver(self, selector: #selector(checkPermission), name: NSApplication.didBecomeActiveNotification, object: nil)
        checkPermission()
    }

    @objc private func checkPermission() {
        Task {
            denied = await store.notifier.isDenied()
            (parent as? MainWindow)?.reload()
        }
    }

    override func parts() -> [NSView] {
        rows = []
        var low = [Make.toggle("Notify me when credit runs low", store.preferences.alertsOn) { [store] in store.preferences.alertsOn = $0 }]
        let ready = store.preferences.selection != nil
        if store.preferences.alertsOn, ready {
            rows = store.thresholds.map { AlertRow(threshold: $0, store: store) }
            low += rows as [NSView]
            let add = Make.button("Add Alert") { [weak self] in self?.add() }
            add.isEnabled = store.thresholds.count < 5
            low.append(Make.line([add, NSView()]))
        }
        let name = Locale.current.localizedString(forCurrencyCode: store.currency) ?? store.currency
        let source = store.isConverted ? "the currency you picked" : "your billing account’s currency"
        let note = ready ? "Amounts are in \(name), \(source). Each alert fires once, then resets when you top up above it."
            : "Alert amounts appear once your balance has loaded."
        var check: [NSView] = []
        if denied {
            check.append(Make.row("Notifications are turned off", Make.button("Open Settings…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
            }))
        }
        check.append(Make.row(testResult ?? "Check that notifications arrive", Make.button("Send Test") { [weak self] in self?.test() }))
        return [
            Make.card(low), Make.label(note, small: true, secondary: true, wraps: true),
            Make.card([Make.toggle("Notify me when credit is added", store.preferences.notifyTopUp) { [store] in store.preferences.notifyTopUp = $0 }]),
            Make.card(check),
        ]
    }

    private func add() {
        view.window?.makeFirstResponder(nil)
        // Half of the lowest alert is a useful "really low now" step.
        let scale = store.alertScale
        let start = store.thresholds.min().map { NSDecimalNumber(decimal: $0).doubleValue / 2 }
            ?? NSDecimalNumber(decimal: Money.suggestedThreshold(for: store.accountCurrency)).doubleValue
        var candidate = scale.snap(store.thresholds.isEmpty ? store.shown(Money(Decimal(start), store.accountCurrency)).double : start)
        while store.thresholds.contains(candidate) { candidate += Decimal(scale.step) }
        store.thresholds.append(candidate)
    }

    private func test() {
        Task {
            let amount = store.balance?.formatted() ?? Money(5, store.currency).formatted()
            let sent = await store.notifier.send(id: "test", title: "Gemini credit is down to \(amount)",
                                                 body: "This is a test. Real alerts look like this.", url: store.billingURL)
            denied = await store.notifier.isDenied()
            testResult = sent ? "Test sent" : "macOS blocked the test"
            (parent as? MainWindow)?.reload()
        }
    }
}

/// One alert: drag the slider, or type an amount.
private final class AlertRow: NSStackView {
    private let store: Store
    private let threshold: Decimal
    private let scale: AlertScale
    private let field = NSTextField()
    private let slider = Slider()
    private var amount: Decimal
    private let hint = Make.label("", small: true, secondary: true)

    init(threshold: Decimal, store: Store) {
        self.store = store
        self.threshold = threshold
        amount = threshold
        scale = store.alertScale
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 5

        field.alignment = .right
        field.bezelStyle = .roundedBezel
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.widthAnchor.constraint(equalToConstant: 100).isActive = true
        field.setAccessibilityLabel("Alert amount")
        field.cell?.sendsActionOnEndEditing = true
        field.onAction { [weak self] in self?.typed() }

        slider.minValue = 0
        slider.maxValue = scale.top
        slider.isContinuous = true
        slider.setAccessibilityLabel("Alert amount")
        slider.onAction { [weak self] in self?.dragged() }
        slider.onRelease = { [weak self] in self.map { $0.save($0.amount) } }

        let remove = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove this alert")!, target: nil, action: nil)
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.toolTip = "Remove this alert"
        remove.onAction { [store] in store.thresholds.removeAll { $0 == threshold } }

        for view in [Make.line([Make.label("When below"), NSView(), field, remove]), slider, hint] {
            addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        show(threshold)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    /// The balance can move while the row is on screen.
    func updateHint() { hint.stringValue = store.explain(threshold: amount) }

    private func show(_ amount: Decimal) {
        self.amount = amount
        field.stringValue = Money(amount, store.currency).short()
        slider.doubleValue = NSDecimalNumber(decimal: amount).doubleValue
        slider.setAccessibilityValueDescription(field.stringValue)
        updateHint()
    }

    private func dragged() {
        show(scale.snap(slider.doubleValue))
        // A drag saves once, when it ends. Arrow keys and VoiceOver save each step.
        if !slider.isDragging { save(amount) }
    }

    private func typed() {
        guard let amount = Money.typed(field.stringValue, currency: store.currency) else { return show(threshold) }
        show(amount)
        save(amount)
    }

    private func save(_ amount: Decimal) {
        guard amount != threshold else { return }
        // Next turn of the run loop, because saving replaces this row while it is in use.
        DispatchQueue.main.async { [store, threshold] in
            store.thresholds = store.thresholds.map { $0 == threshold ? amount : $0 }
        }
    }
}

/// Says when a drag ends. AppKit sends no last action if the value did not change then.
private final class Slider: NSSlider {
    private(set) var isDragging = false
    var onRelease: () -> Void = {}

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        super.mouseDown(with: event)
        isDragging = false
        onRelease()
    }
}

final class SettingsPane: Pane {
    private let profiles = BrowserProfile.installed()
    private lazy var profileID = store.preferences.selection?.profileID ?? profiles.first?.id ?? ""

    override var state: [AnyHashable] {
        let saved = store.preferences
        return [profileID, store.choices, store.isLoadingChoices, store.choicesError, saved.selection, saved.currency, store.currency, store.ratesError,
                saved.refreshMinutes, saved.menuBarStyle, saved.showInDock, saved.dockBadge, store.opensAtLogin]
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        store.loadChoices(profileID: profileID)
    }

    override func parts() -> [NSView] {
        let saved = store.preferences
        var parts = [Make.card([
            Make.menu("Browser", profiles.map { ($0.label, $0.id) }, profileID) { [weak self] in
                self?.profileID = $0
                self?.store.loadChoices(profileID: $0)
            },
            account(),
            Make.menu("Currency", currencies(), saved.currency) { [store] in store.pick(currency: $0) },
        ])]
        if let problem = store.ratesError {
            parts.append(Make.label(problem, small: true, secondary: true, wraps: true))
        } else if store.isConverted {
            let link = Make.button("Rates By Exchange Rate API") { NSWorkspace.shared.open(Rates.source) }
            link.isBordered = false
            link.font = .systemFont(ofSize: 11)
            link.contentTintColor = .linkColor
            parts.append(Make.line([Make.label("Converted from \(store.accountCurrency) once a day.", small: true, secondary: true), link, NSView()]))
        }
        parts += [
            Make.card([
                Make.menu("Check the balance every", [2, 5, 15, 30, 60].map { ($0 == 60 ? "hour" : "\($0) minutes", $0) }, saved.refreshMinutes) { [store] in
                    store.preferences.refreshMinutes = $0
                },
                Make.toggle("Open at login", store.opensAtLogin) { [store] in store.opensAtLogin = $0 },
            ]),
            Make.card([
                Make.menu("Show in the menu bar", MenuBarStyle.allCases.map { ($0.title, $0) }, saved.menuBarStyle) { [store] in store.preferences.menuBarStyle = $0 },
                Make.toggle("Show in the Dock", saved.showInDock) { [store] in store.preferences.showInDock = $0 },
                Make.menu("Balance on the Dock icon", DockBadge.allCases.map { ($0.title, $0) }, saved.dockBadge, enabled: saved.showInDock) { [store] in
                    store.preferences.dockBadge = $0
                },
            ]),
            Make.label("Prepay Bar \(Store.version). Reads your browser’s Google sign-in on this Mac and sends it only to Google. Not affiliated with Google.",
                       small: true, secondary: true, wraps: true),
        ]
        return parts
    }

    private func account() -> NSView {
        if let problem = store.choicesError { return Make.label(problem, secondary: true, wraps: true) }
        if store.isLoadingChoices, store.choices.isEmpty { return Make.row("Billing account", Make.label("Loading…", secondary: true)) }
        var options: [(title: String, value: Selection?)?] = store.choices.map { (label($0), $0) }
        if !store.choices.contains(where: { $0 == store.preferences.selection }) { options.insert(("Choose…", nil), at: 0) }
        return Make.menu("Billing account", options, store.preferences.selection) { [store] choice in
            guard let choice else { return }
            store.select(choice)
            Task { await store.refresh(userInitiated: true) }
        }
    }

    /// Google names every first account "My Billing Account", so the email tells them apart.
    private func label(_ choice: Selection) -> String {
        let shared = store.choices.filter { $0.account.name == choice.account.name }.count > 1
        return "\(shared ? choice.user.email : choice.account.name) (\(choice.account.currency))"
    }

    private func currencies() -> [(title: String, value: String?)?] {
        func option(_ code: String) -> (title: String, value: String?) {
            ("\(code) – \(Locale.current.localizedString(forCurrencyCode: code) ?? code)", code)
        }
        let common = ["USD", "EUR", "GBP", "INR", "JPY", "CNY", "KRW", "BRL", "CAD", "AUD"]
        // Before the first download the system's list has to do.
        let all = store.rates.map { Array($0.perDollar.keys) } ?? Locale.commonISOCurrencyCodes
        return [("Automatic (\(store.accountCurrency))", nil), nil] + common.map(option) + [nil]
            + all.filter { !common.contains($0) }.sorted().map(option)
    }
}
