import Foundation

/// An amount in the billing account's own currency. Nothing is ever converted.
public struct Money: Sendable, Hashable, Codable {
    public let amount: Decimal
    public let currency: String

    public init(_ amount: Decimal, _ currency: String) {
        self.amount = amount
        self.currency = currency
    }

    public var double: Double { NSDecimalNumber(decimal: amount).doubleValue }

    public func formatted(locale: Locale = .current) -> String {
        amount.formatted(.currency(code: currency).presentation(.narrow).locale(locale))
    }

    /// Drops the decimals once they stop mattering: ₹1,240 rather than ₹1,240.18.
    public func compact(locale: Locale = .current) -> String {
        guard abs(double) >= 1000 else { return formatted(locale: locale) }
        return amount.formatted(.currency(code: currency).presentation(.narrow)
            .precision(.fractionLength(0)).locale(locale))
    }

    /// Leaves out empty decimals: ₹200, but $2.50.
    public func short(locale: Locale = .current) -> String {
        guard amount == Decimal(double.rounded()) else { return formatted(locale: locale) }
        return amount.formatted(.currency(code: currency).presentation(.narrow).precision(.fractionLength(0)).locale(locale))
    }

    /// Reads what someone typed, with or without a symbol, in their own number format.
    public static func typed(_ text: String, currency: String, locale: Locale = .current) -> Decimal? {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.isLenient = true
        formatter.generatesDecimalNumbers = true
        let separators = [formatter.decimalSeparator, formatter.groupingSeparator].compactMap { $0 }.joined()
        let digits = text.filter { $0.isNumber || separators.contains($0) }
        guard !text.contains("-"), digits.contains(where: \.isNumber) else { return nil }
        return (formatter.number(from: digits) as? NSDecimalNumber)?.decimalValue
    }

    /// Reads an amount from Google's page, which we always request in English, so
    /// "," groups digits and "." marks decimals whatever the currency.
    public static func parse(_ source: String, currency: String) -> Money? {
        // Strings from JSONSerialization are bridged UTF-16. Regex ranges on those are
        // off by the extra bytes in "₹" or "€", so copy into native storage first.
        var text = source
        text.makeContiguousUTF8()
        guard let range = text.range(of: #"\d[\d,\u{00A0}\u{202F} ]*(\.\d+)?|\.\d+"#, options: .regularExpression)
        else { return nil }
        let digits = text[range].filter { $0.isNumber || $0 == "." }
        guard var value = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let before = text[..<range.lowerBound]
        if before.contains(where: { "-−–(".contains($0) }) { value.negate() }
        return Money(value, currency)
    }

    /// A sensible first alert, roughly five US dollars, in round local numbers.
    public static func suggestedThreshold(for currency: String) -> Decimal {
        switch currency {
        case "INR": 200
        case "JPY", "TWD", "THB", "PHP", "CZK", "RUB", "UAH", "TRY", "EGP": currency == "JPY" ? 500 : 150
        case "KRW": 5000
        case "IDR", "VND": 100_000
        case "HUF", "CLP", "NGN", "PKR", "KZT", "ARS", "BDT", "LKR", "KES":
            currency == "CLP" || currency == "ARS" || currency == "NGN" ? 5000 : 1500
        case "COP": 20_000
        case "SEK", "NOK", "DKK", "ZAR", "MXN", "HKD", "CNY": 50
        case "BRL", "PLN", "RON", "PEN", "ILS", "MYR", "AED", "SAR", "QAR": 20
        default: 5
        }
    }
}
