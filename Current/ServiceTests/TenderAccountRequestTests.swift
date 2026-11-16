import XCTest
@testable import Tender

@MainActor
final class TenderAccountRequestTests: XCTestCase {
    func testUnauthorizedRequestRenewsTokenAndResendsOriginalBody() async throws {
        var request = URLRequest(url: URL(string: "https://tender.example.invalid/v3/ledger")!)
        request.httpMethod = "PUT"
        request.httpBody = Data("synthetic ledger".utf8)
        request.setValue("Bearer cached-token", forHTTPHeaderField: "Authorization")
        var sentTokens: [String] = []

        let (_, response) = try await TenderAccountRequest.send(request, using: { sent in
            sentTokens.append(sent.value(forHTTPHeaderField: "Authorization") ?? "")
            XCTAssertEqual(sent.url, request.url)
            XCTAssertEqual(sent.httpMethod, "PUT")
            XCTAssertEqual(sent.httpBody, Data("synthetic ledger".utf8))
            return (Data(), self.response(for: request, status: sentTokens.count == 1 ? 401 : 200))
        }, renew: { token in
            XCTAssertEqual(token, "cached-token")
            return "renewed-token"
        })

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(sentTokens, ["Bearer cached-token", "Bearer renewed-token"])
    }

    func testSecondUnauthorizedResponseIsReturnedWithoutAnotherRetry() async throws {
        var request = URLRequest(url: URL(string: "https://tender.example.invalid/v2/connections")!)
        request.setValue("Bearer cached-token", forHTTPHeaderField: "Authorization")
        var attempts = 0
        let (_, response) = try await TenderAccountRequest.send(request, using: { sent in
            attempts += 1
            return (Data(), self.response(for: sent, status: 401))
        }, renew: { _ in "renewed-token" })
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 401)
        XCTAssertEqual(attempts, 2)
    }

    private func response(for request: URLRequest, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }
}
