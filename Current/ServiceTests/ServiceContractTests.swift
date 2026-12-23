import XCTest
@testable import Tender

@MainActor
final class ServiceContractTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.arguments.contains("--ui-testing") else {
            throw XCTSkip("Service tests require the shared scheme's isolated --ui-testing host.")
        }
        #if !targetEnvironment(simulator)
        throw XCTSkip("Service tests run only in a disposable simulator.")
        #endif
    }

    func testSignOutClearsRequestsWaitingForTheNextPerson() {
        let keys = ["openShopping", QuickActionsIntent.pendingKey, "pendingAIConnection"]
        for key in keys { UserDefaults.standard.set("waiting", forKey: key) }
        TenderVoiceRequest.shared.open("Show my balance")
        AccountAuth().signOut()
        for key in keys { XCTAssertNil(UserDefaults.standard.object(forKey: key), key) }
        XCTAssertNil(TenderVoiceRequest.shared.pending)
    }

    func testBankConfigurationAcceptsHTTPSAndSimulatorLoopback() {
        for server in ["https://example.invalid", "https://example.invalid/api", "https://example.invalid:8443", "http://127.0.0.1:8123", "http://localhost:8123"] {
            XCTAssertNotNil(BankConfiguration(server: server, token: "synthetic").url, server)
        }
    }

    func testBankConfigurationRejectsInsecureOrAmbiguousEndpoints() {
        for server in ["http://example.invalid", "ftp://example.invalid", "example.invalid", "", "https:///", "https://user:secret@example.invalid", "https://user@example.invalid", "https://example.invalid?token=secret", "https://example.invalid#fragment", "http://127.0.0.2"] {
            XCTAssertNil(BankConfiguration(server: server, token: "synthetic").url, server)
        }
    }

    func testBankConfigurationCodableDoesNotRequireKeychain() throws {
        let configuration = BankConfiguration(server: "https://example.invalid/api", token: "synthetic-token")
        let copy = try JSONDecoder().decode(BankConfiguration.self, from: JSONEncoder().encode(configuration))
        XCTAssertEqual(copy.server, configuration.server)
        XCTAssertEqual(copy.token, configuration.token)
    }

    func testHostedBankSessionAllowsOnlyUncredentialedPlaidHTTPS() {
        let good = hosted("https://secure.plaid.com/link/session")
        XCTAssertEqual(good.safeURL, good.url)
        for url in ["http://secure.plaid.com/link", "https://secure.plaid.com.evil.invalid/link", "https://evil.invalid/secure.plaid.com", "https://user@secure.plaid.com/link", "https://user:pass@secure.plaid.com/link"] {
            XCTAssertNil(hosted(url).safeURL, url)
        }
    }

    func testBankCallbackRequiresExactSessionAndRejectsDuplicateParameters() {
        let expected = "test-session"
        XCTAssertTrue(BankAuthenticationSession.matches(URL(string: "tender://bank-link-complete?session=test-session")!, sessionID: expected))
        XCTAssertTrue(BankAuthenticationSession.matches(URL(string: "tender://bank-link-complete?extra=1&session=test-session")!, sessionID: expected))
        for value in ["https://bank-link-complete?session=test-session", "tender://other?session=test-session", "tender://user@bank-link-complete?session=test-session", "tender://bank-link-complete", "tender://bank-link-complete?session=other", "tender://bank-link-complete?session", "tender://bank-link-complete?session=test-session&session=test-session", "tender://bank-link-complete?session=test-session&session=other"] {
            XCTAssertFalse(BankAuthenticationSession.matches(URL(string: value)!, sessionID: expected), value)
        }
    }

    func testBankCallbackDecodesPercentEncodedSessionOnce() {
        XCTAssertTrue(BankAuthenticationSession.matches(URL(string: "tender://bank-link-complete?session=test%2Fsession")!, sessionID: "test/session"))
        XCTAssertFalse(BankAuthenticationSession.matches(URL(string: "tender://bank-link-complete?session=test%252Fsession")!, sessionID: "test/session"))
    }

    func testBankAuthenticationRejectsUnsafeSessionBeforeOpeningBrowser() async {
        let session = BankAuthenticationSession()
        for value in [hosted("https://evil.invalid", presentation: "inApp"), hosted("https://secure.plaid.com", presentation: nil)] {
            do { try await session.open(value); XCTFail("Unsafe session was accepted") }
            catch { XCTAssertEqual(error.localizedDescription, "Secure bank login is unavailable. Please try again later.") }
        }
        session.cancel(); session.cancel()
    }

    func testBankDiagnosticSummaryIncludesOnlyPresentValuesInStableOrder() throws {
        let complete: BankDiagnostic = try decode(#"{"code":"ITEM_LOGIN_REQUIRED","type":"ITEM_ERROR","requestID":"req-1","sessionID":"link-1"}"#)
        XCTAssertEqual(complete.summary, "Error: ITEM_LOGIN_REQUIRED\nType: ITEM_ERROR\nRequest: req-1\nLink session: link-1")
        let partial: BankDiagnostic = try decode(#"{"requestID":"req-2"}"#)
        XCTAssertEqual(partial.summary, "Request: req-2")
        let absent: BankDiagnostic = try decode("{}")
        XCTAssertEqual(absent.summary, "")
    }

    func testBankLinkStatusAndConnectionResponseContracts() throws {
        let token: LinkTokenResponse = try decode(#"{"linkToken":"synthetic-link","environment":"production"}"#)
        XCTAssertEqual(token.linkToken, "synthetic-link")
        XCTAssertEqual(token.environment, "production")
        let status: BankStatus = try decode(#"{"environment":"production","connectionCount":2,"oauthConfigured":true}"#)
        XCTAssertEqual(status.connectionCount, 2); XCTAssertTrue(status.oauthConfigured); XCTAssertNil(status.linkMode)
        let connections: BankConnectionsResponse = try decode(#"{"connections":[{"id":"item-1","name":"Synthetic Bank"}]}"#)
        XCTAssertEqual(connections.connections.first?.id, "item-1")
        XCTAssertEqual(connections.connections.first?.name, "Synthetic Bank")
        let result: HostedBankResult = try decode(#"{"status":"failed","diagnostic":{"code":"FAILED"}}"#)
        XCTAssertEqual(result.status, "failed"); XCTAssertEqual(result.diagnostic?.summary, "Error: FAILED")
        let missing: HostedBankSessionResponse = try decode(#"{"session":null}"#)
        XCTAssertNil(missing.session)
    }

    func testBankAccountAndSyncEnvelopesRetainErrorsAndReconnectState() throws {
        let accounts: BankAccountsResponse = try decode(#"{"accounts":[],"errors":["Synthetic failure"],"cached":true,"environment":"production"}"#)
        XCTAssertTrue(accounts.cached); XCTAssertEqual(accounts.errors, ["Synthetic failure"])
        let sync: BankSyncResponse = try decode(#"{"environment":"production","accounts":[],"items":[],"connectionIssues":[{"itemID":"item-1","name":"Synthetic Bank","requiresReauthentication":true,"message":"Reconnect"}],"errors":[],"balancesCheckedAt":null,"activityCheckedAt":null}"#)
        XCTAssertNil(sync.balancesCheckedAt); XCTAssertNil(sync.activityCheckedAt)
        XCTAssertEqual(sync.connectionIssues.first?.id, "item-1")
        XCTAssertEqual(sync.connectionIssues.first?.requiresReauthentication, true)
        let activity: BankActivityResponse = try decode(#"{"environment":"production","items":[],"errors":[{"itemID":"item-1","message":"Unavailable"}]}"#)
        XCTAssertEqual(activity.errors.first?.itemID, "item-1"); XCTAssertEqual(activity.errors.first?.message, "Unavailable")
    }

    func testIncompleteBankEnvelopesFailInsteadOfSilentlyInventingSuccess() {
        XCTAssertThrowsError(try decode(#"{"accounts":[],"environment":"production"}"#) as BankAccountsResponse)
        XCTAssertThrowsError(try decode(#"{"environment":"production","connectionCount":"2","oauthConfigured":true}"#) as BankStatus)
        XCTAssertThrowsError(try decode(#"{"linkToken":"token"}"#) as LinkTokenResponse)
        XCTAssertThrowsError(try decode(#"{"environment":"production","accounts":[],"items":[],"errors":[]}"#) as BankSyncResponse)
    }

    func testConnectionCodesAcceptWhatPeopleTypePasteOrScan() {
        let full = String(repeating: "ab", count: 32)
        XCTAssertEqual(AIConnectionCode.read("abcd-2345"), "ABCD2345")
        XCTAssertEqual(AIConnectionCode.read(" ABCD 2345 \n"), "ABCD2345")
        XCTAssertEqual(AIConnectionCode.read(full.uppercased()), full)
        XCTAssertEqual(AIConnectionCode.read("tender://ai-connect?request=" + full), full)
        for bad in ["", "ABCD234", "ABCD-23456", "ABCD-234O", "ABCD-2341", "../health", "tender://ai-connect?request=short"] { XCTAssertNil(AIConnectionCode.read(bad), bad) }
    }
    func testOnlyTheAppsOwnQRCodeStartsAConnection() {
        let full = String(repeating: "ab", count: 32)
        XCTAssertEqual(AIConnectionCode.scanned("tender://ai-connect?request=" + full), full)
        for other in ["", full, "ABCD-2345", "https://example.com/?request=" + full, "tender://shopping?request=" + full, "tender://ai-connect"] { XCTAssertNil(AIConnectionCode.scanned(other), other) }
    }
    func testAddToClaudeLinkFillsInTheForm() {
        let link = AIConnectionsClient.addToClaude.absoluteString
        XCTAssertTrue(link.hasPrefix("https://claude.ai/customize/connectors?modal=add-custom-connector&connectorName="))
        XCTAssertTrue(link.hasSuffix("&connectorUrl=https%3A%2F%2Ftender%2Dai%2Dconnections%2Etender%2Dbank%2Dbridge%2Eworkers%2Edev%2Fmcp"), link)
        let values = URLComponents(string: link)?.queryItems
        XCTAssertEqual(values?.first { $0.name == "connectorUrl" }?.value, AIConnectionsClient.address)
        XCTAssertEqual(values?.first { $0.name == "connectorName" }?.value, AppName.text)
    }
    func testAIConnectionAndAuthorizationContracts() throws {
        let list: AIConnectionList = try decode(#"{"connections":[{"id":"connection-1","provider":"chatgpt","scopes":["ledger:read","ledger:write"]}]}"#)
        XCTAssertEqual(list.connections.first?.provider, .chatgpt)
        XCTAssertEqual(list.connections.first?.scopes, ["ledger:read", "ledger:write"])
        let request: AIAuthorizationRequest = try decode(#"{"id":"request-1","provider":"claude","clientName":"Synthetic Client","redirectHost":"client.example.invalid","scopes":["ledger:read"],"expiresAt":"2026-11-09T20:00:00.123Z","approved":false}"#)
        XCTAssertEqual(request.id, "request-1"); XCTAssertNil(request.clientDomain)
        XCTAssertEqual(request.provider, .claude); XCTAssertFalse(request.approved)
        XCTAssertEqual(request.expiresAt, "2026-11-09T20:00:00.123Z")
        let encoded = try JSONEncoder().encode(request)
        XCTAssertEqual(try JSONDecoder().decode(AIAuthorizationRequest.self, from: encoded).redirectHost, "client.example.invalid")
        let health: AIServiceStatus = try decode(#"{"configured":false}"#)
        XCTAssertFalse(health.configured)
        let _: AIEmptyResponse = try decode("{}")
    }

    func testAIResponsesRejectUnknownProviderAndMissingConsentFields() {
        XCTAssertThrowsError(try decode(#"{"connections":[{"id":"a","provider":"unrecognized","scopes":[]}]}"#) as AIConnectionList)
        XCTAssertThrowsError(try decode(#"{"id":"a","provider":"chatgpt","clientName":"Client","redirectHost":"example.invalid","scopes":[],"expiresAt":"later"}"#) as AIAuthorizationRequest)
        XCTAssertThrowsError(try decode(#"{"configured":"true"}"#) as AIServiceStatus)
    }

    func testServiceErrorsPreserveUserFacingMessageAndStatus() {
        XCTAssertEqual(BankError.message("Synthetic error").localizedDescription, "Synthetic error")
        XCTAssertEqual(BankError.offline.localizedDescription, "You’re offline. Saved bank information may be outdated.")
        let cloud = CloudServiceError(status: 409, message: "Review conflicting changes")
        XCTAssertEqual(cloud.status, 409); XCTAssertEqual(cloud.localizedDescription, "Review conflicting changes")
    }

    func testAIClientBlocksCloudNetworkingInIsolatedTestHost() async {
        do {
            let _: AIServiceStatus = try await AIConnectionsClient(auth: nil, accountScope: nil).call("health", authenticated: false)
            XCTFail("Cloud networking should be blocked")
        } catch { XCTAssertEqual(error.localizedDescription, "AI networking is disabled during UI tests.") }
    }

    func testSignedOutAuthHasNoStorageScopeAndRejectsBankAccess() async {
        let auth = AccountAuth()
        XCTAssertNil(auth.uid); XCTAssertNil(auth.storageKey); XCTAssertNil(auth.profile)
        do { _ = try await auth.bankConfiguration(expectedScope: "synthetic-scope"); XCTFail("Signed-out bank access was accepted") }
        catch { XCTAssertEqual(error.localizedDescription, "Sign in again to connect your bank.") }
        auth.message = "Old error"; auth.forgetSession()
        XCTAssertNil(auth.message); XCTAssertEqual(auth.email, "")
        XCTAssertFalse(auth.busy)
    }

    func testAccountCreationRejectsInvalidNamesBeforeAnyAuthRequest() async {
        let auth = AccountAuth()
        for name in ["", " \n\t ", String(repeating: "a", count: 81), "Member\u{0000}Name"] {
            await auth.emailLogin("synthetic@example.invalid", password: "synthetic", create: true, name: name)
            XCTAssertEqual(auth.message, "Enter your name to create your profile.")
            XCTAssertNil(auth.uid); XCTAssertFalse(auth.busy)
        }
    }

    func testProfileLoadingWithoutSessionReturnsWithoutNetwork() async {
        let auth = AccountAuth()
        await auth.loadProfileIfNeeded()
        XCTAssertFalse(auth.profileLoading); XCTAssertNil(auth.profile); XCTAssertNil(auth.message)
    }

    func testBankNetworkStatusUsesDeterministicUITestState() {
        let status = BankNetworkStatus()
        XCTAssertFalse(status.isOffline); XCTAssertEqual(status.revision, 0)
    }

    private func hosted(_ url: String, presentation: String? = "inApp") -> HostedBankSession {
        HostedBankSession(id: "synthetic-session", url: URL(string: url)!, expiresAt: Date(timeIntervalSince1970: 0), presentation: presentation)
    }

    private func decode<T: Decodable>(_ json: String) throws -> T {
        try JSONDecoder.tender.decode(T.self, from: Data(json.utf8))
    }
}
