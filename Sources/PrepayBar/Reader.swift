import Foundation
import PrepayCore

/// Reads the balance from Google. Refreshes run this in a short-lived copy of the app,
/// because networking keeps several megabytes for as long as its process lives.
struct Reader {
    private let client = AIStudioClient(version: Store.version)

    /// One line of the helper's output.
    private enum Message: Codable {
        case reading(Snapshot), failure(PrepayError)
    }

    // MARK: Helper process

    /// Yields the balance, then the same reading with fresh spend history if asked for.
    static func inHelper(includeSpend: Bool) -> AsyncThrowingStream<Snapshot, Error> {
        AsyncThrowingStream { continuation in
            Task.detached {
                let helper = Process()
                let output = Pipe()
                helper.executableURL = Bundle.main.executableURL
                helper.arguments = ["--read"] + (includeSpend ? ["--spend"] : [])
                helper.standardOutput = output
                helper.standardError = FileHandle.nullDevice
                do {
                    try helper.run()
                    for try await line in output.fileHandleForReading.bytes.lines {
                        switch try JSONDecoder().decode(Message.self, from: Data(line.utf8)) {
                        case .reading(let snapshot): continuation.yield(snapshot)
                        case .failure(let error): throw error
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// `--read`: the helper's side. The account and last reading come from the saved settings.
    static func runHelper(includeSpend: Bool) async {
        func send(_ message: Message) {
            guard let data = try? JSONEncoder().encode(message) else { return }
            FileHandle.standardOutput.write(data + Data("\n".utf8))
        }
        do {
            let reader = Reader()
            var (reading, cookies) = try await reader.balance(selection: Preferences.load().selection, known: Snapshot.load())
            send(.reading(reading))
            if includeSpend, let spend = await reader.spend(reading.selection, cookies: cookies) {
                reading.spend = spend
                send(.reading(reading))
            }
        } catch {
            send(.failure(error as? PrepayError ?? .offline))
        }
    }

    // MARK: Reading

    private func balance(selection saved: Selection?, known: Snapshot?) async throws -> (Snapshot, [Cookie]) {
        var selection: Selection
        if let saved { selection = saved } else { selection = try await discover() }
        guard let profile = BrowserProfile.installed().first(where: { $0.id == selection.profileID }) else {
            throw PrepayError.noBrowserProfile(selection.profileID)
        }
        let cookies = try CookieReader.googleCookies(from: profile)
        let page: PortalPage
        do {
            page = try await client.portal(account: selection.account, cookies: cookies, user: selection.user.index)
        } catch let error as PrepayError {
            // Signing in or out of another Google account renumbers them. Find ours by email.
            guard error != .offline,
                  let users = try? await client.googleAccounts(cookies: cookies),
                  let moved = users.first(where: { $0.email == selection.user.email }), moved != selection.user
            else {
                if case .signedOut = error { throw PrepayError.signedOut(profile.label) }
                throw error
            }
            selection.user = moved
            page = try await client.portal(account: selection.account, cookies: cookies, user: moved.index)
        }
        let known = known?.selection.account == selection.account ? known : nil
        if page.balance == nil, known?.page.balance != nil { throw PrepayError.pageChanged("the balance") }
        return (Snapshot(selection: selection, page: page, spend: known?.spend, date: Date()), cookies)
    }

    /// Thirty days, so the forecast also works at the start of a month. Nil keeps the
    /// older figures.
    private func spend(_ selection: Selection, cookies: [Cookie]) async -> SpendReport? {
        let start = PageParser.pacific.date(byAdding: .day, value: -29, to: Date())!
        let parts = PageParser.pacific.dateComponents([.year, .month, .day], from: start)
        return try? await client.spend(account: selection.account, since: parts, cookies: cookies, user: selection.user.index)
    }

    /// First run: use the first signed-in account that has a prepaid balance.
    private func discover() async throws -> Selection {
        var firstError: PrepayError?
        var fallback: Selection?
        for profile in BrowserProfile.installed() {
            do {
                for selection in try await selections(in: profile) {
                    let jar = try CookieReader.googleCookies(from: profile)
                    let page = try? await client.portal(account: selection.account, cookies: jar, user: selection.user.index)
                    if page?.balance != nil { return selection }
                    fallback = fallback ?? selection
                }
            } catch let error as PrepayError {
                switch error {
                case .noBrowserProfile: continue
                case .needsFullDiskAccess, .keychainDenied, .offline: throw error
                default: firstError = firstError ?? error
                }
            }
        }
        if let fallback { return fallback }
        throw firstError ?? .noBillingAccount
    }

    func selections(in profile: BrowserProfile) async throws -> [Selection] {
        // Off the main thread: macOS may stop here to ask about the Keychain.
        let jar = try await Task.detached { try CookieReader.googleCookies(from: profile) }.value
        let users: [GoogleAccount]
        do { users = try await client.googleAccounts(cookies: jar) } catch PrepayError.signedOut {
            throw PrepayError.signedOut(profile.label)
        }
        let client = client
        let accounts = await withTaskGroup(of: (Int, [BillingAccount]).self) { group in
            for user in users {
                group.addTask { (user.index, (try? await client.billingAccounts(cookies: jar, user: user.index)) ?? []) }
            }
            var results: [Int: [BillingAccount]] = [:]
            for await (index, result) in group { results[index] = result }
            return results
        }
        return users.flatMap { user in
            (accounts[user.index] ?? []).map { Selection(profileID: profile.id, user: user, account: $0) }
        }
    }
}
