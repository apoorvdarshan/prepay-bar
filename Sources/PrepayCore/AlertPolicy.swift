import Foundation

/// Decides when a balance deserves a notification: once each time it falls to a
/// threshold, and again only after it has been back above that threshold.
public struct AlertPolicy: Sendable, Equatable, Codable {
    /// Thresholds already announced for the current dip.
    public private(set) var fired: Set<Decimal> = []

    public init() {}

    /// Returns the lowest newly crossed threshold, so falling through two at once
    /// produces one notification rather than two.
    public mutating func evaluate(balance: Decimal, thresholds: [Decimal]) -> Decimal? {
        let crossed = Set(thresholds.filter { balance <= $0 })
        let new = crossed.subtracting(fired)
        fired = crossed
        return new.min()
    }
}

public enum Forecast {
    /// Average spend per day over the last seven finished days, and how long the
    /// balance lasts at that pace. Today is left out because it is incomplete.
    public static func daysLeft(balance: Double, days: [DailySpend], now: Date = Date()) -> (perDay: Double, days: Int)? {
        let today = PageParser.pacific.startOfDay(for: now)
        let recent = days.filter { $0.day < today }.sorted { $0.day < $1.day }.suffix(7)
        guard recent.count >= 3, balance > 0 else { return nil }
        let perDay = recent.reduce(0) { $0 + $1.amount } / Double(recent.count)
        guard perDay > 0 else { return nil }
        return (perDay, Int(min(balance / perDay, 9999)))
    }
}
