import Foundation

public enum PrepayError: LocalizedError, Codable, Equatable, Sendable {
    case noBrowserProfile(String)
    case needsFullDiskAccess(String)
    case unreadableCookies(String)
    case keychainDenied(String)
    case signedOut(String)
    case noBillingAccount
    case http(Int)
    case offline
    case pageChanged(String)

    public var errorDescription: String? {
        switch self {
        case .noBrowserProfile(let name): "\(name) was not found on this Mac."
        case .needsFullDiskAccess(let name): "macOS is blocking access to \(name)'s sign-in."
        case .unreadableCookies(let name): "\(name) was busy. Trying again on the next refresh."
        case .keychainDenied(let name): "Keychain access to “\(name) Safe Storage” was not allowed."
        case .signedOut(let name): "Not signed in to Google AI Studio in \(name)."
        case .noBillingAccount: "This Google account has no Gemini API billing account."
        case .http(let code): "Google answered with an error (\(code))."
        case .offline: "No internet connection."
        case .pageChanged(let what): "Google changed its billing page, so \(what) could not be read."
        }
    }

    public var advice: String? {
        switch self {
        case .noBrowserProfile: "Pick another browser in Settings."
        case .needsFullDiskAccess: "Turn on Prepay Bar in Full Disk Access, then relaunch it."
        case .keychainDenied: "Refresh, then choose Always Allow when macOS asks."
        case .signedOut: "Open AI Studio in that browser, sign in, then refresh."
        case .noBillingAccount: "Set up billing in AI Studio, or pick another Google account in Settings."
        case .pageChanged: "Check for an update to Prepay Bar."
        case .unreadableCookies, .http, .offline: nil
        }
    }

    /// Problems that will not fix themselves, so a low balance could be missed.
    public var needsUser: Bool {
        switch self {
        case .offline, .http, .unreadableCookies: false
        default: true
        }
    }
}
