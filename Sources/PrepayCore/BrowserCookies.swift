import CommonCrypto
import CryptoKit
import Foundation
import Security
import SQLite3

/// A Chromium-family browser we know how to read.
public struct Browser: Sendable, Hashable, Identifiable {
    public let name: String
    let folder: String
    let keychainService: String
    let keychainAccount: String

    public var id: String { name }

    public static let all: [Browser] = [
        Browser(name: "Chrome", folder: "Google/Chrome",
                keychainService: "Chrome Safe Storage", keychainAccount: "Chrome"),
        Browser(name: "Brave", folder: "BraveSoftware/Brave-Browser",
                keychainService: "Brave Safe Storage", keychainAccount: "Brave"),
        Browser(name: "Edge", folder: "Microsoft Edge",
                keychainService: "Microsoft Edge Safe Storage", keychainAccount: "Microsoft Edge"),
        Browser(name: "Arc", folder: "Arc/User Data",
                keychainService: "Arc Safe Storage", keychainAccount: "Arc"),
        Browser(name: "Vivaldi", folder: "Vivaldi",
                keychainService: "Vivaldi Safe Storage", keychainAccount: "Vivaldi"),
        Browser(name: "Chromium", folder: "Chromium",
                keychainService: "Chromium Safe Storage", keychainAccount: "Chromium"),
    ]

    var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
    }
}

/// One profile inside a browser, e.g. Chrome's "Default".
public struct BrowserProfile: Sendable, Hashable, Identifiable {
    public let browser: Browser
    public let directory: String
    public let displayName: String

    public var id: String { "\(browser.name)/\(directory)" }
    public var label: String { "\(browser.name) · \(displayName)" }

    /// Newer Chromium builds keep the database under Network/, older ones do not.
    var cookieDatabase: URL? {
        let base = browser.root.appendingPathComponent(directory, isDirectory: true)
        return ["Network/Cookies", "Cookies"]
            .map { base.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Every profile of every installed browser, in the order we try them.
    public static func installed() -> [BrowserProfile] {
        Browser.all.flatMap { browser -> [BrowserProfile] in
            guard FileManager.default.fileExists(atPath: browser.root.path) else { return [] }
            var names = ["Default": "Default"]
            if let data = try? Data(contentsOf: browser.root.appendingPathComponent("Local State")),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let profile = json["profile"] as? [String: Any],
               let cache = profile["info_cache"] as? [String: [String: Any]] {
                names = cache.mapValues { $0["name"] as? String ?? "" }
            }
            return names
                .map { BrowserProfile(browser: browser, directory: $0.key,
                                      displayName: $0.value.isEmpty ? $0.key : $0.value) }
                .sorted { $0.directory.localizedStandardCompare($1.directory) == .orderedAscending }
        }
    }
}

public struct Cookie: Sendable, Equatable {
    public let host: String
    public let path: String
    public let name: String
    public let value: String

    public init(host: String, path: String = "/", name: String, value: String) {
        self.host = host
        self.path = path
        self.name = name
        self.value = value
    }

    /// Domain cookies (leading dot) match subdomains; host-only cookies match exactly.
    func matches(_ url: URL) -> Bool {
        guard let target = url.host()?.lowercased() else { return false }
        let hostMatches = host.hasPrefix(".")
            ? target == host.dropFirst() || target.hasSuffix(host)
            : target == host
        guard hostMatches else { return false }
        let requestPath = url.path().isEmpty ? "/" : url.path()
        guard path != "/" else { return true }
        return requestPath == path || requestPath.hasPrefix(path.hasSuffix("/") ? path : path + "/")
    }
}

/// Reads Google cookies from a browser profile. It never writes to the profile, and
/// the values stay in memory for one refresh only.
public enum CookieReader {
    public static func googleCookies(from profile: BrowserProfile) throws -> [Cookie] {
        guard let database = profile.cookieDatabase else {
            throw PrepayError.noBrowserProfile(profile.label)
        }
        // Check the file before the Keychain, so a missing permission is reported
        // without first showing a Keychain prompt.
        let rows = try encryptedRows(in: database, browser: profile.browser.name)
        guard !rows.isEmpty else { throw PrepayError.signedOut(profile.label) }
        let key = try KeyCache.shared.key(for: profile.browser)
        return rows.compactMap { row in
            if !row.plain.isEmpty {
                return Cookie(host: row.host, path: row.path, name: row.name, value: row.plain)
            }
            guard let value = decrypt(row.encrypted, key: key, host: row.host) else { return nil }
            return Cookie(host: row.host, path: row.path, name: row.name, value: value)
        }
    }

    private struct Row {
        let host: String, path: String, name: String, plain: String
        let encrypted: Data
    }

    private static func encryptedRows(in database: URL, browser: String) throws -> [Row] {
        guard let handle = FileHandle(forReadingAtPath: database.path) else {
            throw PrepayError.needsFullDiskAccess(browser)
        }
        try? handle.close()

        // immutable=1 reads without taking locks, so the running browser is unaffected.
        var components = URLComponents()
        components.scheme = "file"
        components.path = database.path
        components.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard let uri = components.string,
              sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK
        else { throw PrepayError.needsFullDiskAccess(browser) }

        let sql = """
        SELECT host_key, path, name, value, encrypted_value FROM cookies
        WHERE host_key IN ('.google.com', 'aistudio.google.com', '.aistudio.google.com',
                           'payments.google.com', '.payments.google.com')
        ORDER BY length(path) DESC, creation_utc ASC
        """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw PrepayError.unreadableCookies(browser)
        }
        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
        var rows: [Row] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                var blob = Data()
                if let bytes = sqlite3_column_blob(statement, 4) {
                    blob = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 4)))
                }
                rows.append(Row(host: text(0), path: text(1), name: text(2), plain: text(3), encrypted: blob))
            case SQLITE_DONE:
                return rows
            default:
                // The browser wrote to the file mid-read. The next refresh retries.
                throw PrepayError.unreadableCookies(browser)
            }
        }
    }

    /// Chromium on macOS: AES-128-CBC, IV of 16 spaces, "v10" prefix. Newer builds
    /// put SHA-256(host) in front of the value.
    static func decrypt(_ encrypted: Data, key: Data, host: String) -> String? {
        guard encrypted.starts(with: Data("v10".utf8)) else { return nil }
        let payload = Data(encrypted.dropFirst(3))
        guard !payload.isEmpty, payload.count % kCCBlockSizeAES128 == 0 else { return nil }
        guard var plain = crypt(CCOperation(kCCDecrypt), payload, key: key) else { return nil }
        let digest = Data(SHA256.hash(data: Data(host.utf8)))
        if plain.starts(with: digest) { plain = Data(plain.dropFirst(digest.count)) }
        return String(data: plain, encoding: .utf8)
    }

    static func crypt(_ operation: CCOperation, _ input: Data, key: Data) -> Data? {
        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        let capacity = output.count
        var moved = 0
        let status = key.withUnsafeBytes { keyBytes in
            input.withUnsafeBytes { inputBytes in
                CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                        keyBytes.baseAddress, key.count, iv,
                        inputBytes.baseAddress, input.count, &output, capacity, &moved)
            }
        }
        return status == kCCSuccess ? Data(output.prefix(moved)) : nil
    }

    /// PBKDF2-HMAC-SHA1, salt "saltysalt", 1003 rounds, 16 bytes.
    static func deriveKey(from password: Data) -> Data {
        var derived = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        _ = password.withUnsafeBytes { bytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                 bytes.bindMemory(to: Int8.self).baseAddress, password.count,
                                 salt, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                 &derived, derived.count)
        }
        return Data(derived)
    }
}

/// Keeps the derived key in memory so macOS asks for the Keychain at most once per launch.
final class KeyCache: @unchecked Sendable {
    static let shared = KeyCache()
    private let lock = NSLock()
    private var keys: [String: Data] = [:]

    func key(for browser: Browser) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        if let key = keys[browser.name] { return key }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: browser.keychainService,
            kSecAttrAccount as String: browser.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let password = item as? Data else {
            throw PrepayError.keychainDenied(browser.name)
        }
        let key = CookieReader.deriveKey(from: password)
        keys[browser.name] = key
        return key
    }
}
