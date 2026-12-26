import AppKit
import Observation
import PrepayCore
import ServiceManagement

@MainActor
@Observable
final class Store {
    enum Tab: String, CaseIterable, Identifiable {
        case balance = "Balance", alerts = "Alerts", settings = "Settings"
        var id: Self { self }
    }

    var tab = Tab.balance
    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            if persists { preferences.save() }
            onChange()
        }
    }
    private(set) var snapshot: Snapshot?
    private(set) var error: PrepayError?
    private(set) var isRefreshing = false
    /// Accounts found for the profile shown in Settings.
    private(set) var choices: [Selection] = []
    private(set) var isLoadingChoices = false
    private(set) var choicesError: String?

    /// Lets the app delegate redraw the menu bar item and the Dock icon.
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored let notifier = Notifier()
    @ObservationIgnored private let persists: Bool
    @ObservationIgnored private let client = AIStudioClient(version: Store.version)
    @ObservationIgnored private var spendDate = Date.distantPast
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var choicesTask: Task<Void, Never>?
    @ObservationIgnored private var choicesProfileID: String?
    @ObservationIgnored private var warnedAboutFailure = false

    /// False for sample data, which is drawn without animation.
    var isLive: Bool { persists }

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    init() {
        persists = true
        preferences = .load()
        snapshot = .load()
        if snapshot?.selection.account != preferences.selection?.account { snapshot = nil }
    }

    /// Fixed values for layout checks and README pictures. Saves nothing.
    init(sample: Snapshot, preferences: Preferences, error: PrepayError? = nil) {
        persists = false
        self.preferences = preferences
        self.error = error
        snapshot = sample
        choices = [sample.selection]
    }

    // MARK: Derived values

    var balance: Money? { snapshot?.page.balance }
    var currency: String { preferences.selection?.account.currency ?? "USD" }

    var thresholds: [Decimal] {
        get { preferences.selection.flatMap { preferences.thresholds[$0.account.id] } ?? [] }
        set {
            guard let id = preferences.selection?.account.id else { return }
            preferences.thresholds[id] = Array(Set(newValue)).sorted(by: >)
        }
    }

    var isLow: Bool {
        guard preferences.alertsOn, let balance, let highest = thresholds.max() else { return false }
        return balance.amount <= highest
    }

    /// How full the tank is, compared with the last top-up.
    var level: Double? {
        guard let balance, let full = capacity, full > 0 else { return nil }
        return min(max(balance.double / full, 0), 1)
    }

    var capacity: Double? {
        guard let balance else { return nil }
        return max(snapshot?.page.lastTopUp?.double ?? 0, balance.double)
    }

    var forecast: (perDay: Double, days: Int)? {
        guard let balance, let days = snapshot?.spend?.days else { return nil }
        return Forecast.daysLeft(balance: balance.double, days: days)
    }

    var billingURL: URL {
        guard let selection = preferences.selection else { return URL(string: "https://aistudio.google.com/billing")! }
        return URL(string: "https://aistudio.google.com/u/\(selection.user.index)/billing?billing=\(selection.account.shortID)")!
    }

    func money(_ value: Double) -> String { Money(Decimal(value), currency).formatted() }

    // MARK: Refreshing

    func refresh(userInitiated: Bool = false) async {
        guard persists, !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            onChange()
        }
        do {
            let (reading, cookies) = try await readBalance()
            // The account may have been switched in Settings while this was loading.
            guard preferences.selection?.account == reading.selection.account else { return }
            let previous = snapshot
            // The balance is what matters, so show it before asking for the spend history.
            snapshot = reading
            error = nil
            onChange()
            if userInitiated || reading.spend == nil || Date().timeIntervalSince(spendDate) > 1800 {
                await readSpend(cookies: cookies)
            }
            snapshot?.save()
            failures = 0
            warnedAboutFailure = false
            await announce(reading, previous: previous)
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

    private func readBalance() async throws -> (Snapshot, [Cookie]) {
        if preferences.selection == nil { try await discover() }
        guard var selection = preferences.selection else { throw PrepayError.noBillingAccount }
        guard let profile = BrowserProfile.installed().first(where: { $0.id == selection.profileID }) else {
            throw PrepayError.noBrowserProfile(selection.profileID)
        }
        let cookies = try await cookies(profile)
        let page: PortalPage
        do {
            page = try await client.portal(account: selection.account, cookies: cookies, user: selection.user.index)
        } catch let error as PrepayError {
            // Signing in or out of another Google account renumbers them. Find ours by email.
            guard error != .offline,
                  let users = try? await client.googleAccounts(cookies: cookies),
                  let moved = users.first(where: { $0.email == selection.user.email }), moved != selection.user
            else {
                if case .signedOut = error { throw PrepayError.signedOut(profile.label) }
                throw error
            }
            selection.user = moved
            page = try await client.portal(account: selection.account, cookies: cookies, user: moved.index)
            if preferences.selection?.account == selection.account { preferences.selection = selection }
        }
        let known = snapshot?.selection.account == selection.account ? snapshot : nil
        if page.balance == nil, known?.page.balance != nil { throw PrepayError.pageChanged("the balance") }

        return (Snapshot(selection: selection, page: page, spend: known?.spend, date: Date()), cookies)
    }

    /// Thirty days, so the forecast also works at the start of a month. A failure keeps
    /// the older figures.
    private func readSpend(cookies: [Cookie]) async {
        guard let selection = snapshot?.selection else { return }
        let start = PageParser.pacific.date(byAdding: .day, value: -29, to: Date())!
        let parts = PageParser.pacific.dateComponents([.year, .month, .day], from: start)
        guard let fresh = try? await client.spend(account: selection.account, since: parts, cookies: cookies, user: selection.user.index),
              snapshot?.selection.account == selection.account else { return }
        snapshot?.spend = fresh
        spendDate = Date()
    }

    private func cookies(_ profile: BrowserProfile) async throws -> [Cookie] {
        // Off the main thread: macOS may stop here to ask about the Keychain.
        try await Task.detached { try CookieReader.googleCookies(from: profile) }.value
    }

    /// First run: use the first signed-in account that has a prepaid balance.
    private func discover() async throws {
        var firstError: PrepayError?
        var fallback: Selection?
        for profile in BrowserProfile.installed() {
            do {
                for selection in try await selections(in: profile) {
                    let jar = try await cookies(profile)
                    let page = try? await client.portal(account: selection.account, cookies: jar, user: selection.user.index)
                    if page?.balance != nil { return select(selection) }
                    fallback = fallback ?? selection
                }
            } catch let error as PrepayError {
                switch error {
                case .noBrowserProfile: continue
                case .needsFullDiskAccess, .keychainDenied, .offline: throw error
                default: firstError = firstError ?? error
                }
            }
        }
        if let fallback { return select(fallback) }
        throw firstError ?? .noBillingAccount
    }

    private func selections(in profile: BrowserProfile) async throws -> [Selection] {
        let jar = try await cookies(profile)
        let users: [GoogleAccount]
        do { users = try await client.googleAccounts(cookies: jar) } catch PrepayError.signedOut {
            throw PrepayError.signedOut(profile.label)
        }
        let client = client
        let accounts = await withTaskGroup(of: (Int, [BillingAccount]).self) { group in
            for user in users {
                group.addTask { (user.index, (try? await client.billingAccounts(cookies: jar, user: user.index)) ?? []) }
            }
            var results: [Int: [BillingAccount]] = [:]
            for await (index, result) in group { results[index] = result }
            return results
        }
        return users.flatMap { user in
            (accounts[user.index] ?? []).map { Selection(profileID: profile.id, user: user, account: $0) }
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
                found = try await selections(in: profile)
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
        guard let balance = reading.page.balance else { return }
        let id = reading.selection.account.id
        if preferences.alertsOn {
            var policy = preferences.alertState[id] ?? AlertPolicy()
            let crossed = policy.evaluate(balance: balance.amount, thresholds: thresholds)
            if crossed != nil {
                var body = "It dropped below your \(Money(crossed!, balance.currency).formatted()) alert."
                if let forecast { body += " \(Self.daysLeft(forecast.days)) at this week’s pace." }
                let sent = await notifier.send(id: "low", title: "Gemini credit is down to \(balance.formatted())",
                                               body: body, url: billingURL)
                // If macOS refused it, leave the alert armed so it can still arrive later.
                if sent { preferences.alertState[id] = policy }
            } else if preferences.alertState[id] != policy {
                preferences.alertState[id] = policy
            }
        }
        if preferences.notifyTopUp, let before = previous?.page.balance, previous?.selection.account.id == id,
           before.currency == balance.currency, balance.amount > before.amount {
            let added = Money(balance.amount - before.amount, balance.currency)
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
        get { access(keyPath: \.opensAtLogin); return SMAppService.mainApp.status == .enabled }
        set {
            withMutation(keyPath: \.opensAtLogin) {
                try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            }
        }
    }

    func openBilling() { Notifier.open(billingURL, profileID: preferences.selection?.profileID) }
}
