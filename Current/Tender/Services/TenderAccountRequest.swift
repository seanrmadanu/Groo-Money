import Foundation
import OSLog

@MainActor
enum TenderAccountRequest {
    private static let log = Logger(subsystem: "com.sean.tender", category: "AccountAuthorization")

    static func send(_ request: URLRequest,
                     using transport: (URLRequest) async throws -> (Data, URLResponse),
                     renew: (String) async throws -> String) async throws -> (Data, URLResponse) {
        let result = try await transport(request)
        guard (result.1 as? HTTPURLResponse)?.statusCode == 401,
              let authorization = request.value(forHTTPHeaderField: "Authorization"),
              authorization.hasPrefix("Bearer ") else { return result }

        try Task.checkCancellation()
        let trace = TenderTrace.begin(.accountRetry)
        var outcome = TenderTraceOutcome.failed
        defer { trace.end(Task.isCancelled ? .cancelled : outcome) }
        let host = request.url?.host ?? "Tender service"
        log.notice("\(host, privacy: .public) rejected Tender account authorization. Renewing the session.")
        let token: String
        do { token = try await renew(String(authorization.dropFirst("Bearer ".count))) }
        catch {
            if !Task.isCancelled { log.error("Tender account token renewal failed for \(host, privacy: .public).") }
            throw error
        }
        try Task.checkCancellation()

        var retry = request
        retry.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let renewed = try await transport(retry)
        if (renewed.1 as? HTTPURLResponse)?.statusCode == 401 {
            log.error("\(host, privacy: .public) rejected Tender account authorization after renewal.")
            outcome = .rejected
        } else if let response = renewed.1 as? HTTPURLResponse, (200..<300).contains(response.statusCode) {
            outcome = .success
        }
        return renewed
    }
}
