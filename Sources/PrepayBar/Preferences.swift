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

struct Preferences: Codable, Equatable {
    var selection: Selection?
    /// Alert amounts per billing account, because each has its own currency.
    var thresholds: [String: [Decimal]] = [:]
    var alertState: [String: AlertPolicy] = [:]
    var alertsOn = true
    var notifyTopUp = false
    var refreshMinutes = 5
    var showInDock = true
    var dockBadge = DockBadge.whenLow
    var showAmountInMenuBar = true

    private static let key = "preferences"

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
