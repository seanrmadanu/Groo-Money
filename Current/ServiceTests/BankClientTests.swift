import XCTest
@testable import Tender

@MainActor

final class BankClientTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.arguments.contains("--ui-testing"),
              !ProcessInfo.processInfo.arguments.contains("--bank-import-test") else {
            throw XCTSkip("Tests need isolated storage and the real client with loopback transport.")
        }
        #if !targetEnvironment(simulator)
        throw XCTSkip("Loopback tests are simulator-only.")
        #endif
    }

    func testInvalidConfigurationAndShortTokensFailBeforeNetworking() async {
        for configuration in [BankConfiguration(server: "http://example.invalid", token: String(repeating: "x", count: 32)),
                              BankConfiguration(server: "https://example.invalid", token: "short")] {
            do { let _: BankStatus = try await BankClient(configuration: configuration).call("v1/status"); XCTFail("Invalid configuration was accepted") }
            catch { XCTAssertEqual(error.localizedDescription, "Save your bank bridge URL and access token first.") }
        }
    }

    func testAccountScopedClientWithoutAuthFailsBeforeNetworking() async {
        let client = BankClient(configuration: BankConfiguration(server: "https://example.invalid", token: ""), accountScope: "synthetic-scope")
        do { let _: BankStatus = try await client.call("v1/status"); XCTFail("Missing account authentication was accepted") }
        catch { XCTAssertEqual(error.localizedDescription, "Sign in again to connect your bank.") }
    }

    func testCallSendsBearerRouteMethodAndJSONBody() async throws {
        let stub = try await LoopbackHTTPStub.start(.init(body: #"{"linkToken":"synthetic-link","environment":"production"}"#))
        defer { stub.stop() }
        let result: LinkTokenResponse = try await client(stub).call("v1/link-token", method: "POST", body: ["institutionName": "Synthetic Bank"])
        XCTAssertEqual(result.linkToken, "synthetic-link")
        let request = try XCTUnwrap(stub.recordedRequests.first)
        XCTAssertTrue(request.hasPrefix("POST /v1/link-token HTTP/1.1"))
        XCTAssertTrue(request.lowercased().contains("authorization: bearer " + String(repeating: "x", count: 32)))
        XCTAssertTrue(request.lowercased().contains("content-type: application/json"))
        let body = try XCTUnwrap(request.components(separatedBy: "\r\n\r\n").last?.data(using: .utf8))
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: body), ["institutionName": "Synthetic Bank"])
    }

    func testCallAcceptsWholeFractionalAndOffsetBankTimestamps() async throws {
        let values: [(String, TimeInterval)] = [
            ("2026-11-09T20:00:00Z", 1_794_254_400),
            ("2026-11-09T20:00:00.125Z", 1_794_254_400.125),
            ("2026-11-09T12:00:00-08:00", 1_794_254_400)
        ]
        for (timestamp, epoch) in values {
            let body = #"{"session":{"id":"synthetic","url":"https://secure.plaid.com/link","expiresAt":"TIMESTAMP","presentation":"inApp"}}"#.replacingOccurrences(of: "TIMESTAMP", with: timestamp)
            let stub = try await LoopbackHTTPStub.start(.init(body: body))
            defer { stub.stop() }
            let result: HostedBankSessionResponse = try await client(stub).call("v1/link-session")
            XCTAssertEqual(try XCTUnwrap(result.session).expiresAt.timeIntervalSince1970, epoch, accuracy: 0.001)
        }
    }

    func testSyncDecodesBankBalanceAndActivityDatesTogether() async throws {
        let body = #"{"environment":"production","accounts":[{"id":"a","name":"Synthetic Checking","mask":"1234","currency":"USD","availableCents":12345,"currentCents":13000,"retrievedAt":"2026-11-09T20:00:00.125Z"}],"items":[{"id":"item-1","checkedAt":"2026-11-09T20:00:00Z","transactions":[]}],"connectionIssues":[],"errors":[],"balancesCheckedAt":"2026-11-09T20:00:00.125Z","activityCheckedAt":"2026-11-09T20:00:00Z"}"#
        let stub = try await LoopbackHTTPStub.start(.init(body: body)); defer { stub.stop() }
        let result: BankSyncResponse = try await client(stub).call("v1/sync", method: "POST")
        XCTAssertEqual(result.accounts.first?.availableCents, 12345)
        XCTAssertEqual(result.accounts.first?.retrievedAt, result.balancesCheckedAt)
        XCTAssertEqual(result.items.first?.checkedAt, result.activityCheckedAt)
        XCTAssertEqual(try XCTUnwrap(result.balancesCheckedAt).timeIntervalSince(XCTUnwrap(result.activityCheckedAt)), 0.125, accuracy: 0.001)
    }

    func testInvalidBankTimestampProducesActionableError() async throws {
        let stub = try await LoopbackHTTPStub.start(.init(body: #"{"session":{"id":"synthetic","url":"https://secure.plaid.com/link","expiresAt":"not-a-date"}}"#))
        defer { stub.stop() }
        do { let _: HostedBankSessionResponse = try await client(stub).call("v1/link-session"); XCTFail("Invalid timestamp was accepted") }
        catch { XCTAssertEqual(error.localizedDescription, "The bank service returned an invalid timestamp.") }
    }

    func testMalformedSuccessfulResponseIsNotTreatedAsSuccess() async throws {
        let stub = try await LoopbackHTTPStub.start(.init(body: "not-json")); defer { stub.stop() }
        do { let _: BankStatus = try await client(stub).call("v1/status"); XCTFail("Invalid JSON was accepted") }
        catch { XCTAssertTrue(error is DecodingError) }
    }

    func testUnauthorizedAndRateLimitedResponsesUseSpecificErrors() async throws {
        for (code, message) in [(401, "The bridge access token was rejected. Check your saved configuration."),
                                (429, "Wait one minute before refreshing balances again.")] {
            let stub = try await LoopbackHTTPStub.start(.init(status: code, body: #"{"error":"Ignore this untrusted replacement"}"#)); defer { stub.stop() }
            do { let _: BankStatus = try await client(stub).call("v1/status"); XCTFail("HTTP error was accepted") }
            catch { XCTAssertEqual(error.localizedDescription, message) }
        }
    }

    func testSelectedServiceErrorsSurfaceBoundedServerMessage() async throws {
        for code in [400, 404, 409, 502, 503] {
            let stub = try await LoopbackHTTPStub.start(.init(status: code, body: #"{"error":"Synthetic reconnect required"}"#)); defer { stub.stop() }
            do { let _: BankStatus = try await client(stub).call("v1/status"); XCTFail("HTTP error was accepted") }
            catch { XCTAssertEqual(error.localizedDescription, "Synthetic reconnect required") }
        }
    }

    func testUnexpectedStatusAndOversizedErrorMessageUseSafeFallback() async throws {
        for response in [LoopbackHTTPStub.Response(status: 500, body: #"{"error":"Internal implementation detail"}"#),
                         LoopbackHTTPStub.Response(status: 400, body: "{\"error\":\"" + String(repeating: "x", count: 500) + "\"}") ] {
            let stub = try await LoopbackHTTPStub.start(response); defer { stub.stop() }
            do { let _: BankStatus = try await client(stub).call("v1/status"); XCTFail("HTTP error was accepted") }
            catch { XCTAssertEqual(error.localizedDescription, "The bank service couldn’t complete this request. Your ledger balances haven’t changed.") }
        }
    }

    func testRedirectIsRejectedWithoutFollowingAnotherRequest() async throws {
        let stub = try await LoopbackHTTPStub.start(.init(status: 302, body: "{}", headers: ["Location": "http://127.0.0.1:1/do-not-follow"]))
        defer { stub.stop() }
        do { let _: BankStatus = try await client(stub).call("v1/status"); XCTFail("Redirect was followed") }
        catch { XCTAssertEqual(error.localizedDescription, "The bank service couldn’t complete this request. Your ledger balances haven’t changed.") }
        XCTAssertEqual(stub.recordedRequests.count, 1)
    }

    func testExchangeAndDisconnectUseExpectedHTTPMethods() async throws {
        let stub = try await LoopbackHTTPStub.start(.init(body: #"{"ok":true}"#)); defer { stub.stop() }
        try await client(stub).exchange("synthetic-public-token", institution: "Synthetic Bank")
        try await client(stub).disconnect()
        XCTAssertEqual(stub.recordedRequests.count, 2)
        XCTAssertTrue(stub.recordedRequests[0].hasPrefix("POST /v1/exchange HTTP/1.1"))
        XCTAssertTrue(stub.recordedRequests[1].hasPrefix("DELETE /v1/connections HTTP/1.1"))
        let data = try XCTUnwrap(stub.recordedRequests[0].components(separatedBy: "\r\n\r\n").last?.data(using: .utf8))
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: data), ["publicToken": "synthetic-public-token", "institutionName": "Synthetic Bank"])
    }

    private func client(_ stub: LoopbackHTTPStub) -> BankClient {
        BankClient(configuration: BankConfiguration(server: stub.serverURL, token: String(repeating: "x", count: 32)))
    }
}
