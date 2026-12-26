import Foundation

/// The numbers Google renders on the AI Studio billing page.
public struct PortalPage: Sendable, Equatable, Codable {
    public var balance: Money?
    public var lastTopUp: Money?
    public var lastTopUpDate: String?
    public var autoReload: Bool?

    public init(balance: Money? = nil, lastTopUp: Money? = nil, lastTopUpDate: String? = nil, autoReload: Bool? = nil) {
        self.balance = balance
        self.lastTopUp = lastTopUp
        self.lastTopUpDate = lastTopUpDate
        self.autoReload = autoReload
    }
}

public struct DailySpend: Sendable, Hashable, Identifiable, Codable {
    public let day: Date
    public let amount: Double
    public var id: Date { day }

    public init(day: Date, amount: Double) {
        self.day = day
        self.amount = amount
    }
}

public struct SpendReport: Sendable, Equatable, Codable {
    public var total: Money?
    public var days: [DailySpend]

    public init(total: Money?, days: [DailySpend]) {
        self.total = total
        self.days = days
    }

    /// Spend so far in the current calendar month, Pacific time.
    public func monthToDate(now: Date = Date()) -> Double {
        days.filter { PageParser.pacific.isDate($0.day, equalTo: now, toGranularity: .month) }.reduce(0) { $0 + $1.amount }
    }
}

public struct BillingAccount: Sendable, Hashable, Identifiable, Codable {
    /// "billingAccounts/XXXXXX-XXXXXX-XXXXXX"
    public let resource: String
    public let name: String
    public let currency: String

    public var id: String { resource }
    public var shortID: String { resource.replacingOccurrences(of: "billingAccounts/", with: "") }

    public init(resource: String, name: String, currency: String) {
        self.resource = resource
        self.name = name
        self.currency = currency
    }
}

public struct GoogleAccount: Sendable, Hashable, Identifiable, Codable {
    public let index: Int
    public let email: String
    public var id: Int { index }

    public init(index: Int, email: String) {
        self.index = index
        self.email = email
    }
}

public enum PageParser {
    /// Google bills in Pacific time whatever the account's country.
    public static let pacific: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    // MARK: Portal HTML

    public static func portal(_ html: String, currency: String) -> PortalPage {
        var page = PortalPage()
        let text = plainText(html)
        if let raw = firstGroup(#"class="[^"]*\bb3-balance-card-headline\b[^"]*"[^>]*>([^<]+)<"#, in: html) {
            page.balance = Money.parse(decodeEntities(raw), currency: currency)
        }
        if page.balance == nil,
           let raw = firstGroup(#"Credit balance\s*\n\s*([^\n]*\d[^\n]*)"#, in: text) {
            page.balance = Money.parse(raw, currency: currency)
        }
        if let raw = firstGroup(#"([^\n]*\d[^\n]*?) added on [^\n]+"#, in: text) {
            page.lastTopUp = Money.parse(raw, currency: currency)
            page.lastTopUpDate = firstGroup(#"added on ([^\n]+)"#, in: text)?.trimmingCharacters(in: .whitespaces)
        }
        if let state = firstGroup(#"Auto-reload:\s*(On|Off)"#, in: text) { page.autoReload = state == "On" }
        return page
    }

    static func plainText(_ html: String) -> String {
        var text = html
        for pattern in [#"(?s)<script\b.*?</script>"#, #"(?s)<style\b.*?</style>"#, #"<[^>]+>"#] {
            text = text.replacingOccurrences(of: pattern, with: "\n", options: .regularExpression)
        }
        return decodeEntities(text).replacingOccurrences(of: #"\s*\n\s*"#, with: "\n", options: .regularExpression)
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        for (entity, value) in ["&nbsp;": " ", "&euro;": "€", "&pound;": "£", "&yen;": "¥",
                                "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        while let range = result.range(of: #"&#(x[0-9A-Fa-f]+|\d+);"#, options: .regularExpression) {
            let body = result[range].dropFirst(2).dropLast()
            let code = body.hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            result.replaceSubrange(range, with: code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "")
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: JSON arrays

    /// `[[[resource, name, currency, …], …]]`
    public static func billingAccounts(_ data: Data) -> [BillingAccount]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        guard let rows = root.first as? [Any] else { return [] }
        return rows.compactMap { row in
            guard let row = row as? [Any], row.count > 2,
                  let resource = row[0] as? String, resource.hasPrefix("billingAccounts/"),
                  let currency = row[2] as? String, currency.count == 3 else { return nil }
            return BillingAccount(resource: resource, name: row[1] as? String ?? "Billing account", currency: currency)
        }
    }

    /// The spend widget is a layout tree. Points look like `[["x",[null,ms]],["y",[null,cost]],…]`
    /// and the headline is the text right after "Total cost".
    public static func spend(_ data: Data, currency: String) -> SpendReport? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        var strings: [String] = []
        var days: [Date: Double] = [:]
        func number(_ value: Any?) -> Double? {
            ((value as? [Any])?.last { !($0 is NSNull) } as? NSNumber)?.doubleValue
        }
        func walk(_ node: Any) {
            if let list = node as? [Any] {
                var fields: [String: Any] = [:]
                for case let pair as [Any] in list where pair.count == 2 {
                    if let key = pair[0] as? String { fields[key] = pair[1] }
                }
                if let x = number(fields["x"]), let y = number(fields["y"]) {
                    // Each point is stamped with the end of its day, at midnight Pacific time.
                    let end = Date(timeIntervalSince1970: x / 1000)
                    days[pacific.startOfDay(for: end.addingTimeInterval(-12 * 3600)), default: 0] += y
                    return
                }
                list.forEach(walk)
            } else if let map = node as? [String: Any] {
                if let text = (map["1002"] as? [Any])?.last as? String { strings.append(text) }
                map.keys.sorted().forEach { walk(map[$0]!) }
            }
        }
        walk(root)
        var total: Money?
        if let index = strings.firstIndex(of: "Total cost"), index + 1 < strings.count {
            total = Money.parse(strings[index + 1], currency: currency)
        }
        guard total != nil || !days.isEmpty else { return nil }
        return SpendReport(total: total, days: days.map { DailySpend(day: $0.key, amount: $0.value) }
            .sorted { $0.day < $1.day })
    }

    static func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
