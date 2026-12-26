import AppKit
import PrepayCore
import ServiceManagement

@MainActor
final class Store {
    enum Tab: String, CaseIterable, Identifiable {
        case balance = "Balance", alerts = "Alerts", settings = "Settings"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .balance: "chart.bar"
            case .alerts: "bell"
            case .settings: "gearshape"
            }
        }
    }

    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            if persists { preferences.save() }
            onChange()
        }
    }
    private(set) var snapshot: Snapshot?
    private(set) var error: PrepayError?
    private(set) var isRefreshing = false { didSet { onChange() } }
    private(set) var rates = Rates.saved
    /// Why the picked currency cannot be shown yet.
    private(set) var ratesError: String?
    /// Accounts found for the profile shown in Settings.
    private(set) var choices: [Selection] = []
    private(set) var isLoadingChoices = false { didSet { onChange() } }
    private(set) var choicesError: String?

    /// Lets the app delegate redraw everything on screen.
    var onChange: () -> Void = {}
    let notifier = Notifier()
    private let persists: Bool
    private var spendDate = Date.distantPast
    private var failures = 0
    private var choicesTask: Task<Void, Never>?
    private var choicesProfileID: String?
    private var warnedAboutFailure = false

    nonisolated static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    init() {
        persists = true
        preferences = .load()
        snapshot = .load()
        if snapshot?.selection.account != preferences.selection?.account { snapshot = nil }
    }

    /// Fixed values for layout checks and README pictures. Saves nothing.
    init(sample: Snapshot, preferences: Preferences, rates: Rates? = nil, error: PrepayError? = nil) {
        persists = false
        self.rates = rates
        self.preferences = preferences
        self.error = error
        snapshot = sample
        choices = [sample.selection]
    }

    // MARK: Derived values

    var balance: Money? { snapshot?.page.balance.map(shown) }
    var isFresh: Bool { error == nil && snapshot.map { Date().timeIntervalSince($0.date) < 60 } ?? false }

    var accountCurrency: String { preferences.selection?.account.currency ?? "USD" }

    /// The picked currency once there is a rate for it, otherwise the account's.
    var currency: String {
        guard let picked = preferences.currency, rates?.convert(1, from: accountCurrency, to: picked) != nil else { return accountCurrency }
        return picked
    }

    var isConverted: Bool { currency != accountCurrency }

    /// An amount from Google, in the currency on show.
    func shown(_ money: Money) -> Money {
        guard let amount = rates?.convert(money.amount, from: money.currency, to: currency) else { return money }
        return Money(amount, currency)
    }

    /// Alerts belong to an account and the currency they were set in, so a moving
    /// exchange rate never changes the amount someone chose.
    private var alertsID: String? {
        preferences.selection.map { isConverted ? "\($0.account.id)|\(currency)" : $0.account.id }
    }

    var thresholds: [Decimal] {
        get { alertsID.flatMap { preferences.thresholds[$0] } ?? [] }
        set {
            guard let alertsID else { return }
            preferences.thresholds[alertsID] = Array(Set(newValue)).sorted(by: >)
        }
    }

    var alertScale: AlertScale {
        let amounts = [snapshot?.page.lastTopUp.map(shown), balance].compactMap { $0?.double }
            + thresholds.map { NSDecimalNumber(decimal: $0).doubleValue }
        return AlertScale(covering: amounts.isEmpty ? [NSDecimalNumber(decimal: Money.suggestedThreshold(for: currency)).doubleValue * 4] : amounts)
    }

    /// What an alert amount means in time, which is easier to judge than money.
    func explain(threshold: Decimal) -> String {
        if let balance, balance.amount <= threshold { return "You are already below this" }
        guard let perDay = forecast?.perDay, perDay > 0 else { return "" }
        let rate = shown(Money(Decimal(perDay), accountCurrency)).double
        let days = Int(NSDecimalNumber(decimal: threshold).doubleValue / rate)
        switch days {
        case 0: return "Warns you less than a day before you run out"
        case 1: return "Warns you about 1 day before you run out"
        case 90...: return "Warns you months before you run out"
        default: return "Warns you about \(days) days before you run out"
        }
    }

    var isLow: Bool {
        guard preferences.alertsOn, let balance, let highest = thresholds.max() else { return false }
        return balance.amount <= highest
    }

    var forecast: (perDay: Double, days: Int)? {
        guard let balance = snapshot?.page.balance, let days = snapshot?.spend?.days else { return nil }
        return Forecast.daysLeft(balance: balance.double, days: days)
    }

    var billingURL: URL {
        guard let selection = preferences.selection else { return URL(string: "https://aistudio.google.com/billing")! }
        return URL(string: "https://aistudio.google.com/u/\(selection.user.index)/billing?billing=\(selection.account.shortID)")!
    }

    /// Formats an amount that Google gave in the account's currency.
    func money(_ value: Double) -> String { shown(Money(Decimal(value), accountCurrency)).formatted() }

    // MARK: Refreshing

    func refresh(userInitiated: Bool = false) async {
        guard persists, !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            onChange()
        }
        do {
            let previous = snapshot
            let includeSpend = userInitiated || snapshot?.spend == nil || Date().timeIntervalSince(spendDate) > 1800
            var latest: Snapshot?
            // The balance arrives first, then again with the spend history if it was asked for.
            for try await message in Reader.inHelper(includeSpend: includeSpend) {
                if case .rates(let fresh) = message { use(fresh) }
                guard case .reading(let reading) = message else { continue }
                if preferences.selection == nil { select(reading.selection) }
                // The account may have been switched in Settings while this was loading.
                guard preferences.selection?.account == reading.selection.account else { return }
                // Google renumbers accounts when another one signs in or out.
                if preferences.selection != reading.selection { preferences.selection = reading.selection }
                if latest != nil { spendDate = Date() }
                latest = reading
                snapshot = reading
                error = nil
                reading.save()
                onChange()
            }
            guard let latest else { throw PrepayError.offline }
            failures = 0
            warnedAboutFailure = false
            await announce(latest, previous: previous)
        } catch is CancellationError {
        } catch {
            let problem = error as? PrepayError ?? .offline
            self.error = problem
            failures += 1
            // Silence would look like "everything is fine", so say it once.
            if problem.needsUser, failures >= 3, !warnedAboutFailure, preferences.alertsOn, snapshot != nil {
                warnedAboutFailure = true
                await notifier.send(id: "stuck", title: "Prepay Bar can’t read your balance",
                                    body: [problem.errorDescription, problem.advice].compactMap { $0 }.joined(separator: " "),
                                    url: billingURL)
            }
        }
    }

    // MARK: Currency

    /// Nil goes back to the billing account's own currency.
    func pick(currency: String?) {
        preferences.currency = currency
        ratesError = nil
        carryAlertsOver()
        guard currency != nil, persists, rates?.isStale != false else { return checkRate(for: currency) }
        Task {
            if let fresh = try? await Rates.fetch() { use(fresh) }
            checkRate(for: preferences.currency)
        }
    }

    private func checkRate(for picked: String?) {
        if let picked, picked != currency {
            ratesError = rates == nil ? "Exchange rates could not be loaded, so amounts stay in \(accountCurrency) for now."
                : "There is no exchange rate for \(picked), so amounts stay in \(accountCurrency)."
        }
        onChange()
    }

    private func use(_ fresh: Rates) {
        rates = fresh
        fresh.save()
        ratesError = nil
        carryAlertsOver()
        onChange()
    }

    /// The first time a currency is used, start from the account's alerts in round amounts.
    private func carryAlertsOver() {
        guard isConverted, let alertsID, preferences.thresholds[alertsID] == nil, let account = preferences.selection?.account else { return }
        let scale = alertScale
        thresholds = (preferences.thresholds[account.id] ?? []).map {
            scale.snap(shown(Money($0, account.currency)).double)
        }
    }

    // MARK: Accounts

    func select(_ selection: Selection) {
        guard preferences.selection != selection else { return }
        var updated = preferences
        updated.selection = selection
        if updated.thresholds[selection.account.id] == nil {
            updated.thresholds[selection.account.id] = [Money.suggestedThreshold(for: selection.account.currency)]
        }
        preferences = updated
        carryAlertsOver()
        if snapshot?.selection.account != selection.account {
            snapshot = nil
            error = nil
            spendDate = .distantPast
        }
    }

    /// Runs in the store rather than the Settings view, so leaving that tab does not
    /// cancel it. Picking another browser does.
    func loadChoices(profileID: String) {
        guard persists, let profile = BrowserProfile.installed().first(where: { $0.id == profileID }) else { return }
        if isLoadingChoices, choicesProfileID == profileID { return }
        choicesTask?.cancel()
        // Show the account in use straight away while the others load.
        if choicesProfileID != profileID { choices = [preferences.selection].compactMap { $0 }.filter { $0.profileID == profileID } }
        choicesProfileID = profileID
        choicesError = nil
        isLoadingChoices = true
        choicesTask = Task {
            var found: [Selection] = []
            var problem: String?
            do {
                found = try await Reader().selections(in: profile)
                if found.isEmpty { problem = PrepayError.noBillingAccount.errorDescription }
            } catch {
                problem = error.localizedDescription
            }
            // A newer request owns the state now.
            guard !Task.isCancelled else { return }
            choices = found
            choicesError = problem
            isLoadingChoices = false
        }
    }

    // MARK: Alerts

    private func announce(_ reading: Snapshot, previous: Snapshot?) async {
        guard let charged = reading.page.balance, let alertsID else { return }
        let balance = shown(charged)
        if preferences.alertsOn {
            var policy = preferences.alertState[alertsID] ?? AlertPolicy()
            let crossed = policy.evaluate(balance: balance.amount, thresholds: thresholds)
            if crossed != nil {
                var body = "It dropped below your \(Money(crossed!, balance.currency).short()) alert."
                if let forecast { body += " \(Self.daysLeft(forecast.days)) at this week’s pace." }
                let sent = await notifier.send(id: "low", title: "Gemini credit is down to \(balance.formatted())",
                                               body: body, url: billingURL)
                // If macOS refused it, leave the alert armed so it can still arrive later.
                if sent { preferences.alertState[alertsID] = policy }
            } else if preferences.alertState[alertsID] != policy {
                preferences.alertState[alertsID] = policy
            }
        }
        if preferences.notifyTopUp, let before = previous?.page.balance, previous?.selection.account == reading.selection.account,
           before.currency == charged.currency, charged.amount > before.amount {
            let added = shown(Money(charged.amount - before.amount, charged.currency))
            await notifier.send(id: "topup", title: "\(added.formatted()) of credit added",
                                body: "Your Gemini API balance is now \(balance.formatted()).", url: billingURL)
        }
    }

    static func daysLeft(_ days: Int) -> String {
        switch days {
        case 0: "Less than a day left"
        case 1: "About 1 day left"
        case 365...: "More than a year left"
        default: "About \(days) days left"
        }
    }

    // MARK: System

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            onChange()
        }
    }

    func openBilling() { Notifier.open(billingURL, profileID: preferences.selection?.profileID) }
}
