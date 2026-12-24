import Foundation

/// Asks Nova's own server to sort one question with Claude. See docs/nova-paid-model.md.
/// Only the question, the one before it, today's date and the category names are sent.
@MainActor
struct NovaPaidClient {
    static let server = "https://groo-money-nova.tender-bank-bridge.workers.dev"
    enum Reply: Equatable {
        case plan(NovaPlan)
        /// The person used up their questions for today or this month.
        case limit(monthly: Bool)
        /// Off, resting, offline or unsure: Nova uses its free answer.
        case unavailable
    }
    /// Whether this account's person agreed to send questions to Claude. Nil means not asked yet.
    enum Consent {
        private static func key(_ scope: String) -> String { "novaClaudeConsent." + scope }
        static func saved(_ scope: String, in defaults: UserDefaults = .standard) -> Bool? { defaults.object(forKey: key(scope)) as? Bool }
        static func save(_ allowed: Bool, _ scope: String, in defaults: UserDefaults = .standard) { defaults.set(allowed, forKey: key(scope)) }
    }

    var auth: AccountAuth
    var accountScope: String

    func ask(_ question: String, previous: String?, categories: [String], now: Date = Date()) async -> Reply {
        guard Consent.saved(accountScope) == true, auth.storageKey == accountScope,
              let body = Self.body(question, previous: previous, categories: categories, now: now) else { return .unavailable }
        #if DEBUG
        // Tests and made-up accounts never reach the paid server.
        guard !ProcessInfo.processInfo.arguments.contains("--ui-testing") else { return .unavailable }
        #if targetEnvironment(simulator)
        guard !TestAccounts.isOn else { return .unavailable }
        #endif
        #endif
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: NoNovaRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            var request = URLRequest(url: URL(string: Self.server)!.appending(path: "v1/interpret"))
            request.httpMethod = "POST"; request.timeoutInterval = 15; request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer " + (try await auth.bankConfiguration(expectedScope: accountScope)).token, forHTTPHeaderField: "Authorization")
            let (data, _) = try await TenderTrace.data(for: request, in: session, operation: .cloudHTTP)
            guard auth.storageKey == accountScope else { return .unavailable }
            return Self.reply(data)
        } catch { return .unavailable }
    }

    static func body(_ question: String, previous: String?, categories: [String], now: Date, timeZone: TimeZone = .current) -> Data? {
        struct Body: Encodable { var consent = 1; var question: String; var previousQuestion: String; var today: String; var categories: [String] }
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        // The server counts UTF-16 units, as JavaScript does.
        guard !question.isEmpty, question.utf16.count <= 300 else { return nil }
        // The server expects a Gregorian date, whatever calendar the phone uses.
        var gregorian = Calendar(identifier: .gregorian); gregorian.timeZone = timeZone
        let date = gregorian.dateComponents([.year, .month, .day], from: now)
        let names = categories.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && $0.utf16.count <= 40 }
        return try? JSONEncoder().encode(Body(question: question, previousQuestion: previous.flatMap { $0.utf16.count <= 300 ? $0 : nil } ?? "",
                                              today: String(format: "%04d-%02d-%02d", date.year!, date.month!, date.day!), categories: Array(names.prefix(40))))
    }

    static func reply(_ data: Data) -> Reply {
        struct Body: Decodable { var plan: NovaPlan?; var unavailable: String? }
        guard data.count < 20_000, let body = try? JSONDecoder().decode(Body.self, from: data) else { return .unavailable }
        if let plan = body.plan { return .plan(plan) }
        switch body.unavailable {
        case "daily_limit": return .limit(monthly: false)
        case "monthly_limit": return .limit(monthly: true)
        default: return .unavailable
        }
    }
}

private final class NoNovaRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
