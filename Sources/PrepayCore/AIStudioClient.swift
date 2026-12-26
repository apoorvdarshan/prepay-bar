import CryptoKit
import Foundation

/// Talks to the same endpoints the AI Studio billing page uses. All of them are
/// undocumented reads; nothing here can buy credits or change a setting.
public actor AIStudioClient {
    private static let origin = "https://aistudio.google.com"
    private static let studioRPC = "https://alkalimakersuite-pa.clients6.google.com/$rpc/google.internal.alkali.applications.makersuite.v1.MakerSuiteService/"
    private static let billingRPC = "https://cloudconsole-pa.clients6.google.com/$rpc/google.internal.cloud.clientapi.sdui.BillingSduiService/GetSdui"
    /// Google's catalogue ID for the Gemini API service.
    private static let geminiService = "AEFD-7695-64FA"

    private let session: URLSession
    private let userAgent: String
    /// Public web keys AI Studio ships in its own page. Found at runtime.
    private var webKeys: [String] = []
    /// The key each service accepts. Remembering these between checks skips loading the
    /// page and trying them one by one, which was a third of the wait.
    public private(set) var keyForHost: [String: String]
    private var keysAreRemembered: Bool

    public init(version: String = "1.0", keyForHost: [String: String] = [:]) {
        self.keyForHost = keyForHost
        keysAreRemembered = !keyForHost.isEmpty
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 25
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        userAgent = "PrepayBar/\(version) (macOS)"
    }

    // MARK: Calls

    /// Google numbers the accounts signed in to one browser profile 0, 1, 2…
    public func googleAccounts(cookies: [Cookie]) async throws -> [GoogleAccount] {
        var found: [GoogleAccount] = []
        // Nobody can say how many there are, so look in small batches until one is missing.
        for start in [0, 4, 8] {
            let batch = await withTaskGroup(of: (Int, Result<String, Error>).self) { group in
                for index in start..<min(start + 4, 10) {
                    group.addTask {
                        do { return (index, .success(try await self.loadStudioPage(cookies: cookies, user: index))) }
                        catch { return (index, .failure(error)) }
                    }
                }
                var results: [Int: Result<String, Error>] = [:]
                for await (index, result) in group { results[index] = result }
                return results
            }
            for index in batch.keys.sorted() {
                switch batch[index]! {
                case .success(let email):
                    // Past the last account, Google can fall back to the first one.
                    if found.contains(where: { $0.email == email }) { return found }
                    found.append(GoogleAccount(index: index, email: email))
                case .failure(let error):
                    if found.isEmpty { throw error }
                    switch error as? PrepayError {
                    case .signedOut, .http: return found
                    default: throw error
                    }
                }
            }
        }
        return found
    }

    public func billingAccounts(cookies: [Cookie], user: Int) async throws -> [BillingAccount] {
        let data = try await rpc(Self.studioRPC + "ListBillingAccounts", body: [Any](), cookies: cookies, user: user)
        guard let accounts = PageParser.billingAccounts(data) else { throw PrepayError.pageChanged("your billing accounts") }
        return accounts
    }

    public func portal(account: BillingAccount, cookies: [Cookie], user: Int) async throws -> PortalPage {
        let data = try await rpc(Self.studioRPC + "GetEmbeddedPortalParameters",
                                 body: [account.resource, 1], cookies: cookies, user: user)
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let token = reply.first as? String else { throw PrepayError.pageChanged("the balance") }

        var components = URLComponents(string: "https://payments.google.com/payments/u/\(user)/embedded_landing_page")!
        let host = Data(Self.origin.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        components.queryItems = [
            ("hostOrigin", host), ("eo", Self.origin), ("origin", Self.origin), ("ancori", Self.origin),
            ("cori", Self.origin), ("mm", "e"), ("hl", "en"), ("style", ":nav=PT;tn=ais;m2"), ("ebp", token),
        ].map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents leaves "+" alone, but servers read it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")

        let html = try await send(request(components.url!, cookies: cookies))
        return PageParser.portal(String(decoding: html, as: UTF8.self), currency: account.currency)
    }

    public func spend(account: BillingAccount, since start: DateComponents, cookies: [Cookie], user: Int) async throws -> SpendReport {
        let null = NSNull()
        func text(_ value: String) -> [Any] { [null, null, value] }
        func list(_ values: [[Any]]) -> [Any] { [null, null, null, null, null, [values]] }
        func integer(_ value: Int?) -> [Any] { [null, value ?? 1] }
        let date: [Any] = [null, null, null, null, [[
            ["year", integer(start.year)], ["month", integer(start.month)], ["day", integer(start.day)],
        ] as [Any]]]
        let parameters: [Any] = [
            ["customer", text("aistudio")],
            ["billingAccountId", text(account.shortID)],
            ["serviceIds", list([text(Self.geminiService)])],
            ["startDate", date],
            ["featureFlags", list([text("BillingCostOverview_EnableCharting:true"),
                                   text("BillingCostOverview_AutoflexCalculation:true")])],
            ["chartTitle", text("Billing Account Cost for Gemini API")],
        ]
        let locale: [Any] = Array(repeating: null, count: 21) + [["en"]]
        let body: [Any] = ["BILLING_OVERVIEW_AI_STUDIO", [parameters], locale, "10", null, null, null, [4, "15"]]
        let data = try await rpc(Self.billingRPC, body: body, cookies: cookies, user: user)
        guard let report = PageParser.spend(data, currency: account.currency) else {
            throw PrepayError.pageChanged("your spend")
        }
        return report
    }

    // MARK: Plumbing

    private func rpc(_ address: String, body: [Any], cookies: [Cookie], user: Int) async throws -> Data {
        let url = URL(string: address)!
        let data = try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes])
        if keysAreRemembered, let key = keyForHost[url.host()!] {
            do { return try await post(url, data, keys: [key], cookies: cookies, user: user) } catch PrepayError.http(let code) where code == 400 || code == 403 {
                // Google may have rotated its keys, so look them up again.
                keyForHost[url.host()!] = nil
            }
        }
        if webKeys.isEmpty { try await loadStudioPage(cookies: cookies, user: user) }
        return try await post(url, data, keys: keyForHost[url.host()!].map { [$0] } ?? webKeys, cookies: cookies, user: user)
    }

    private func post(_ url: URL, _ body: Data, keys: [String], cookies: [Cookie], user: Int) async throws -> Data {
        var lastError: Error = PrepayError.pageChanged("the billing service")
        for key in keys {
            var request = request(url, cookies: cookies)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
            request.setValue(Self.authorization(cookies: cookies, now: Date()), forHTTPHeaderField: "Authorization")
            request.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
            request.setValue(String(user), forHTTPHeaderField: "X-Goog-AuthUser")
            do {
                let data = try await send(request)
                keyForHost[url.host()!] = key
                return data
            } catch let error as PrepayError {
                // A wrong web key answers 400 or 403, so try the next one.
                guard case .http(let code) = error, code == 400 || code == 403 else { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    /// Loads AI Studio's page once for the web keys and the account's email address.
    @discardableResult
    private func loadStudioPage(cookies: [Cookie], user: Int) async throws -> String {
        let page = try await send(request(URL(string: Self.origin + "/u/\(user)/billing")!, cookies: cookies))
        let html = String(decoding: page, as: UTF8.self)
        let regex = try NSRegularExpression(pattern: #"AIza[\w-]{35}"#)
        var seen = Set<String>()
        let keys = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            .compactMap { Range($0.range, in: html).map { String(html[$0]) } }
            .filter { seen.insert($0).inserted }
        guard !keys.isEmpty else { throw PrepayError.pageChanged("the billing service") }
        webKeys = keys
        return PageParser.firstGroup(#""oPEP7c":"([^"]+@[^"]+)""#, in: html) ?? "Google account \(user + 1)"
    }

    private func request(_ url: URL, cookies: [Cookie]) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(Self.cookieHeader(cookies, for: url), forHTTPHeaderField: "Cookie")
        request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        request.setValue(Self.origin + "/", forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw PrepayError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: return data
        // Google sends signed-out visitors to its login page. We never follow it.
        case 300..<400, 401: throw PrepayError.signedOut("your browser")
        default: throw PrepayError.http(status)
        }
    }

    static func cookieHeader(_ cookies: [Cookie], for url: URL) -> String {
        cookies.filter { $0.matches(url) }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// Google's first-party scheme: SHA-1 of "timestamp cookie origin", one per cookie.
    static func authorization(cookies: [Cookie], now: Date) -> String {
        let stamp = Int(now.timeIntervalSince1970)
        return [("SAPISIDHASH", "SAPISID"), ("SAPISID1PHASH", "__Secure-1PAPISID"), ("SAPISID3PHASH", "__Secure-3PAPISID")]
            .compactMap { scheme, name in
                guard let value = cookies.first(where: { $0.name == name && $0.host == ".google.com" })?.value else { return nil }
                let digest = Insecure.SHA1.hash(data: Data("\(stamp) \(value) \(origin)".utf8))
                return "\(scheme) \(stamp)_" + digest.map { String(format: "%02x", $0) }.joined()
            }
            .joined(separator: " ")
    }
}

/// Following a redirect would resend the Cookie header to wherever it points.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
