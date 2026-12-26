import CommonCrypto
import CryptoKit
import Foundation
import Testing
@testable import PrepayCore

private let us = Locale(identifier: "en_US")

@Suite struct MoneyTests {
    @Test(arguments: [
        ("₹440.65", "INR", "440.65"), ("₹1,23,110.31", "INR", "123110.31"), ("$0.00", "USD", "0"),
        ("€1,234.50", "EUR", "1234.5"), ("¥1,200", "JPY", "1200"), ("-$3.20", "USD", "-3.2"),
        ("−₹12.00", "INR", "-12"), ("CHF 18.40", "CHF", "18.4"), ("₩15,000", "KRW", "15000"),
    ])
    func parses(text: String, currency: String, expected: String) {
        #expect(Money.parse(text, currency: currency) == Money(Decimal(string: expected)!, currency))
    }

    @Test func rejectsTextWithoutDigits() { #expect(Money.parse("—", currency: "USD") == nil) }

    @Test func formatsInTheAccountsCurrency() {
        #expect(Money(440.5, "INR").formatted(locale: us) == "₹440.50")
        #expect(Money(1200, "JPY").formatted(locale: us) == "¥1,200")
        #expect(Money(12345.67, "USD").compact(locale: us) == "$12,346")
        #expect(Money(999.99, "USD").compact(locale: us) == "$999.99")
    }
}

@Suite struct AlertAmountTests {
    @Test(arguments: [
        ("₹1,000", "en_IN", "1000"), ("$2.50", "en_US", "2.5"), ("2.5", "en_US", "2.5"), ("2,50 €", "de_DE", "2.5"),
        ("1.250,5", "de_DE", "1250.5"), ("¥500", "ja_JP", "500"), ("75", "fr_FR", "75"),
    ])
    func readsTypedAmounts(text: String, locale: String, expected: String) {
        #expect(Money.typed(text, currency: "USD", locale: Locale(identifier: locale)) == Decimal(string: expected))
    }

    @Test(arguments: ["", "abc", "-5", "."]) func rejectsNonsense(text: String) {
        #expect(Money.typed(text, currency: "USD", locale: us) == nil)
    }

    @Test(arguments: [(500.0, 10.0), (25, 0.5), (5, 0.1), (3, 0.1), (1_000_000, 20_000), (0, 0.01)])
    func sliderSuitsTheCurrency(most: Double, step: Double) {
        let scale = AlertScale(covering: [most, 0])
        #expect(abs(scale.step - step) < step / 1000)
        #expect(scale.top >= most && scale.top <= max(most, 0.5) + scale.step)
    }

    @Test func sliderStopsAtRoundAmountsAndNeverAtZero() {
        let rupees = AlertScale(covering: [500]), dollars = AlertScale(covering: [25])
        #expect(rupees.snap(203.7) == 200)
        #expect(rupees.snap(0) == 10)
        #expect(dollars.snap(4.8) == 5)
        #expect(dollars.snap(4.6) == Decimal(string: "4.5"))
    }

    @Test func shortDropsOnlyEmptyDecimals() {
        #expect(Money(200, "INR").short(locale: us) == "₹200")
        #expect(Money(2.5, "USD").short(locale: us) == "$2.50")
    }
}

@Suite struct RatesTests {
    let rates = Rates(date: Date(), perDollar: ["USD": 1, "INR": 80, "EUR": 0.5])

    @Test func convertsThroughTheDollar() {
        #expect(rates.convert(160, from: "INR", to: "EUR") == 1)
        #expect(rates.convert(2, from: "USD", to: "INR") == 160)
        #expect(Rates(date: Date(), perDollar: [:]).convert(7, from: "INR", to: "INR") == 7)
    }

    @Test func missingRateIsNotGuessed() { #expect(rates.convert(1, from: "INR", to: "XYZ") == nil) }

    @Test func goStaleAfterADay() {
        #expect(!rates.isStale)
        #expect(Rates(date: Date(timeIntervalSinceNow: -90_000), perDollar: [:]).isStale)
    }
}

@Suite struct ErrorTests {
    @Test(arguments: [PrepayError.signedOut("Chrome · Personal"), .http(503), .offline])
    func survivesTheTripFromTheHelper(error: PrepayError) throws {
        #expect(try JSONDecoder().decode(PrepayError.self, from: JSONEncoder().encode(error)) == error)
    }
}

@Suite struct AlertTests {
    @Test func firesOncePerDipAndRearmsAfterTopUp() {
        var policy = AlertPolicy()
        #expect(policy.evaluate(balance: 300, thresholds: [200, 50]) == nil)
        #expect(policy.evaluate(balance: 199, thresholds: [200, 50]) == 200)
        #expect(policy.evaluate(balance: 120, thresholds: [200, 50]) == nil)
        #expect(policy.evaluate(balance: 50, thresholds: [200, 50]) == 50)
        #expect(policy.evaluate(balance: 700, thresholds: [200, 50]) == nil)
        #expect(policy.evaluate(balance: 180, thresholds: [200, 50]) == 200)
    }

    @Test func oneAlertWhenSeveralAreCrossedTogether() {
        var policy = AlertPolicy()
        #expect(policy.evaluate(balance: 10, thresholds: [200, 50]) == 50)
        #expect(policy.evaluate(balance: 9, thresholds: [200, 50]) == nil)
    }

    @Test func newThresholdAboveTheBalanceFiresAndStateSurvivesRelaunch() throws {
        var policy = AlertPolicy()
        _ = policy.evaluate(balance: 100, thresholds: [150])
        var restored = try JSONDecoder().decode(AlertPolicy.self, from: JSONEncoder().encode(policy))
        #expect(restored.evaluate(balance: 100, thresholds: [150]) == nil)
        #expect(restored.evaluate(balance: 100, thresholds: [150, 120]) == 120)
    }
}

@Suite struct ParserTests {
    // Same structure as Google's page, with invented numbers.
    @Test func portalPage() {
        let html = """
        <script>var x = "Credit balance ₹9.99";</script><div class="b3-balance-card"><div>Credit balance</div>
        <div class="b3-wrap-balance-text"><div class="b3-balance-card-headline">&#8377;1,440.65</div></div></div>
        <span>₹500.00 added on Dec 1</span><span>Auto-reload: On</span>
        """
        let page = PageParser.portal(html, currency: "INR")
        #expect(page.balance == Money(Decimal(string: "1440.65")!, "INR"))
        #expect(page.lastTopUp == Money(500, "INR"))
        #expect(page.lastTopUpDate == "Dec 1")
        #expect(page.autoReload == true)
    }

    @Test func portalFallsBackToTheLabelWhenTheClassChanges() {
        let page = PageParser.portal("<h2>Credit balance</h2><p>$12.34</p>", currency: "USD")
        #expect(page.balance == Money(Decimal(string: "12.34")!, "USD"))
    }

    @Test func portalWithoutABalanceIsNotZero() {
        #expect(PageParser.portal("<h2>Payments</h2><p>Postpay</p>", currency: "USD").balance == nil)
    }

    @Test func billingAccounts() {
        let json = #"[[["billingAccounts/AAAAAA-BBBBBB-CCCCCC","Main","INR",30,null,[1],23110.3]]]"#
        #expect(PageParser.billingAccounts(Data(json.utf8)) ==
            [BillingAccount(resource: "billingAccounts/AAAAAA-BBBBBB-CCCCCC", name: "Main", currency: "INR")])
        #expect(PageParser.billingAccounts(Data("[]".utf8)) == [])
        #expect(PageParser.billingAccounts(Data("<html>".utf8)) == nil)
    }

    @Test func spendReport() throws {
        let json = #"""
        [[[["0",[["color","red"]],{"1000":[[[null,[["font-size","12px"]],{"1002":[null,null,"Cost"]}],
        [null,[["font","x"]],{"1002":[null,null,"₹9.00"]}],[null,[["a","b"]],{"1002":[null,null,"Total cost"]}],
        [null,[["font","x"]],{"1002":[null,null,"₹5.50"]}]]]}]]],[["values",[null,null,null,null,null,[[
        [null,null,null,null,[[["x",[null,1796198400000]],["y",[null,1.5]],["color",[null,null,"Total cost"]]]]],
        [null,null,null,null,[[["x",[null,1796284800000]],["y",[null,4]],["color",[null,null,"Total cost"]]]]]
        ]]]]]]
        """#
        let report = try #require(PageParser.spend(Data(json.utf8), currency: "INR"))
        #expect(report.total == Money(Decimal(string: "5.5")!, "INR"))
        #expect(report.days.map(\.amount) == [1.5, 4])
        // The first point is stamped 2 December 00:00 Pacific, meaning 1 December.
        #expect(PageParser.pacific.dateComponents([.month, .day], from: report.days[0].day) == DateComponents(month: 12, day: 1))
    }
}

@Suite struct SessionTests {
    @Test func cookiesOnlyGoToMatchingHosts() {
        let cookies = [Cookie(host: ".google.com", name: "a", value: "1"),
                       Cookie(host: "payments.google.com", name: "b", value: "2"),
                       Cookie(host: "aistudio.google.com", path: "/app", name: "c", value: "3")]
        func header(_ url: String) -> String { AIStudioClient.cookieHeader(cookies, for: URL(string: url)!) }
        #expect(header("https://payments.google.com/payments") == "a=1; b=2")
        #expect(header("https://aistudio.google.com/billing") == "a=1")
        #expect(header("https://aistudio.google.com/app/x") == "a=1; c=3")
        #expect(header("https://notgoogle.com/") == "")
        #expect(header("https://evilgoogle.com/") == "")
    }

    @Test func authorizationIsAHashAndNeverTheCookie() {
        let cookies = [Cookie(host: ".google.com", name: "SAPISID", value: "secret")]
        let header = AIStudioClient.authorization(cookies: cookies, now: Date(timeIntervalSince1970: 1000))
        let digest = Insecure.SHA1.hash(data: Data("1000 secret https://aistudio.google.com".utf8))
            .map { String(format: "%02x", $0) }.joined()
        #expect(header == "SAPISIDHASH 1000_\(digest)")
    }

    @Test func decryptsChromiumValues() throws {
        let key = CookieReader.deriveKey(from: Data("peanuts".utf8))
        let host = ".google.com"
        let withHash = Data(SHA256.hash(data: Data(host.utf8))) + Data("value".utf8)
        for plain in [withHash, Data("value".utf8)] {
            let sealed = Data("v10".utf8) + (try #require(CookieReader.crypt(CCOperation(kCCEncrypt), plain, key: key)))
            #expect(CookieReader.decrypt(sealed, key: key, host: host) == "value")
        }
        #expect(CookieReader.decrypt(Data("v10short".utf8), key: key, host: host) == nil)
    }
}

@Suite struct ForecastTests {
    @Test func usesFinishedDaysOnly() throws {
        let now = PageParser.pacific.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 9))!
        let days = (0..<8).map { back in
            DailySpend(day: PageParser.pacific.date(byAdding: .day, value: -back, to: PageParser.pacific.startOfDay(for: now))!,
                       amount: back == 0 ? 1000 : 10)
        }
        let forecast = try #require(Forecast.daysLeft(balance: 95, days: days, now: now))
        #expect(forecast.perDay == 10)
        #expect(forecast.days == 9)
        #expect(Forecast.daysLeft(balance: 95, days: Array(days.prefix(2)), now: now) == nil)
    }
}
