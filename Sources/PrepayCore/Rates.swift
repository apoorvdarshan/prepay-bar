import Foundation

/// Daily exchange rates, only fetched when someone picks a currency other than their
/// billing account's. The request carries nothing about the user or their balance.
public struct Rates: Sendable, Equatable, Codable {
    public let date: Date
    public let perDollar: [String: Double]

    public static let source = URL(string: "https://www.exchangerate-api.com")!

    public init(date: Date, perDollar: [String: Double]) {
        self.date = date
        self.perDollar = perDollar
    }

    /// The service publishes once a day.
    public var isStale: Bool { Date().timeIntervalSince(date) > 86_400 }

    public func convert(_ amount: Decimal, from: String, to: String) -> Decimal? {
        if from == to { return amount }
        guard let source = perDollar[from], let target = perDollar[to], source > 0, target > 0 else { return nil }
        return amount * Decimal(target / source)
    }

    public static func fetch() async throws -> Rates {
        struct Reply: Decodable { let result: String; let rates: [String: Double] }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let request = URLRequest(url: URL(string: "https://open.er-api.com/v6/latest/USD")!, timeoutInterval: 15)
        guard let (data, _) = try? await session.data(for: request) else { throw PrepayError.offline }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.result == "success" else {
            throw PrepayError.pageChanged("exchange rates")
        }
        return Rates(date: Date(), perDollar: reply.rates)
    }
}

/// The range of an alert slider. It follows the account's own amounts, so it suits ₹500
/// and $5 alike, and stops at round numbers: 1, 2 or 5 times a power of ten.
public struct AlertScale: Equatable, Sendable {
    public let step: Double
    public let top: Double

    public init(covering amounts: [Double]) {
        let most = max(amounts.max() ?? 0, 0.5)
        let rough = most / 50
        let power = pow(10, floor(log10(rough)))
        // The small allowance keeps rounding errors from skipping a step.
        step = max((([1, 2, 5, 10].first { $0 * power >= rough * 0.999 }) ?? 10) * power, 0.01)
        top = (most / step - 0.001).rounded(.up) * step
    }

    public func snap(_ value: Double) -> Decimal {
        let steps = max((value / step).rounded(), 1)
        var exact = Decimal(steps * step), rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 2, .plain)
        return rounded
    }
}
