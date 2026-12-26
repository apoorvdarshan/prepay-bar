import Foundation
import PrepayCore

/// Which sign-in and billing account the balance comes from.
struct Selection: Codable, Hashable {
    var profileID: String
    var user: GoogleAccount
    var account: BillingAccount
}

enum DockBadge: String, Codable, CaseIterable, Identifiable {
    case never, whenLow, always
    var id: Self { self }
    var title: String {
        switch self {
        case .never: "Never"
        case .whenLow: "When low"
        case .always: "Always"
        }
    }
}

enum MenuBarStyle: String, Codable, CaseIterable, Identifiable {
    case duckAndBalance, balance, duck
    var id: Self { self }
    var title: String {
        switch self {
        case .balance: "Balance"
        case .duckAndBalance: "Duck and balance"
        case .duck: "Duck"
        }
    }
}

struct Preferences: Codable, Equatable {
    var selection: Selection?
    /// Nil follows the billing account.
    var currency: String?
    /// Alert amounts per billing account and, when one was picked, currency.
    var thresholds: [String: [Decimal]] = [:]
    var alertState: [String: AlertPolicy] = [:]
    var alertsOn = true
    var notifyTopUp = false
    var refreshMinutes = 5
    var showInDock = false
    var dockBadge = DockBadge.whenLow
    var menuBarStyle = MenuBarStyle.duckAndBalance

    private static let key = "preferences"

    init() {}

    /// Every field is optional on disk, so an update that adds a setting keeps the
    /// account and alerts already chosen.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        selection = try? values.decodeIfPresent(Selection.self, forKey: .selection)
        currency = try? values.decodeIfPresent(String.self, forKey: .currency)
        thresholds = read(.thresholds, thresholds)
        alertState = read(.alertState, alertState)
        alertsOn = read(.alertsOn, alertsOn)
        notifyTopUp = read(.notifyTopUp, notifyTopUp)
        refreshMinutes = read(.refreshMinutes, refreshMinutes)
        showInDock = read(.showInDock, showInDock)
        dockBadge = read(.dockBadge, dockBadge)
        menuBarStyle = read(.menuBarStyle, menuBarStyle)
    }

    static func load(from defaults: UserDefaults = .standard) -> Preferences {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

/// The last successful reading, kept so the balance shows immediately at launch.
struct Snapshot: Codable, Equatable {
    var selection: Selection
    var page: PortalPage
    var spend: SpendReport?
    var date: Date

    private static let key = "snapshot"

    static func load() -> Snapshot? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

extension Rates {
    private static let key = "rates"

    static var saved: Rates? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Rates.self, from: $0) }
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
