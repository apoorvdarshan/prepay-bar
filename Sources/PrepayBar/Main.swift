import AppKit
import PrepayCore

@main
enum Main {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--render"), index + 1 < arguments.count {
            Render.run(to: URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
            return
        }
        if arguments.contains("--read") {
            Task {
                await Reader.runHelper(includeSpend: arguments.contains("--spend"))
                exit(0)
            }
            dispatchMain()
        }
        if arguments.contains("--check") {
            Task { exit(await Check.run()) }
            dispatchMain()
        }
        let delegate = AppDelegate()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    }
}

/// `--check` prints what the app can read, for bug reports. No email or account ID.
enum Check {
    static func run() async -> Int32 {
        let client = AIStudioClient(version: Store.version)
        for profile in BrowserProfile.installed() {
            do {
                let cookies = try CookieReader.googleCookies(from: profile)
                for user in try await client.googleAccounts(cookies: cookies) {
                    let accounts = try await client.billingAccounts(cookies: cookies, user: user.index)
                    print("\(profile.label), Google account \(user.index + 1): \(accounts.count) billing account(s)")
                    for account in accounts {
                        let page = try await client.portal(account: account, cookies: cookies, user: user.index)
                        print("  balance:", page.balance?.formatted() ?? "none (not prepaid)")
                        let start = PageParser.pacific.date(byAdding: .day, value: -29, to: Date())!
                        let parts = PageParser.pacific.dateComponents([.year, .month, .day], from: start)
                        let spend = try await client.spend(account: account, since: parts, cookies: cookies, user: user.index)
                        print("  spend:", Money(Decimal(spend.monthToDate()), account.currency).formatted(), "this month,", spend.days.count, "days read")
                        if page.balance != nil { return 0 }
                    }
                }
            } catch PrepayError.noBrowserProfile {
            } catch { print("\(profile.label): \(error.localizedDescription)") }
        }
        return 1
    }
}
