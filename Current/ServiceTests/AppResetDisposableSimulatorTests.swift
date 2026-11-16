import XCTest
import Security
import WebKit
@testable import Tender

/// Intentionally exercises a local reset only in the uniquely named disposable
/// simulator created for this suite. Every other simulator/device skips it.
@MainActor
final class AppResetDisposableSimulatorTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.arguments.contains("--ui-testing"),
              ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.contains("Tender Service Tests 20261109") == true,
              ProcessInfo.processInfo.environment["SIMULATOR_UDID"] == "F272BAA6-C304-4ACF-8887-EB4AFEB72087" else {
            throw XCTSkip("App reset is allowed only on the uniquely named disposable Tender service-test simulator.")
        }
        #else
        throw XCTSkip("App reset must never run on a physical device.")
        #endif
    }

    func testLocalResetClearsSyntheticStateAndPreservesUnrelatedKeychainService() async throws {
        let marker = "synthetic-reset-" + UUID().uuidString
        let authQuery = try seedKeychain(service: "com.sean.tender.auth", account: marker)
        let gmailQuery = try seedKeychain(service: "com.sean.tender.gmail", account: marker + "@example.invalid")
        let unrelatedQuery = try seedKeychain(service: "com.sean.tender.service-tests.unrelated", account: marker)
        defer {
            SecItemDelete(authQuery as CFDictionary)
            SecItemDelete(gmailQuery as CFDictionary)
            SecItemDelete(unrelatedQuery as CFDictionary)
        }
        let configuration = BankConfiguration(server: "https://synthetic-reset.example.invalid", token: String(repeating: "x", count: 40))
        try configuration.save()
        XCTAssertEqual(BankConfiguration.load()?.server, configuration.server)
        for query in [authQuery, gmailQuery, unrelatedQuery] {
            XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, nil), errSecSuccess)
        }

        let folders = ["Tender", "TenderAccounts"].map { URL.documentsDirectory.appending(path: $0, directoryHint: .isDirectory) }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(marker.utf8).write(to: folder.appending(path: "synthetic-state.txt"))
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        }
        UserDefaults.standard.set(marker, forKey: "service-tests-reset-marker")
        UserDefaults.standard.set(true, forKey: "openShopping")
        UserDefaults.standard.set(false, forKey: "bankAccessPaused")

        let request = URLRequest(url: URL(string: "https://synthetic-reset.example.invalid/resource")!)
        let response = try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Cache-Control": "max-age=3600"]))
        URLCache.shared.storeCachedResponse(CachedURLResponse(response: response, data: Data(marker.utf8)), for: request)
        XCTAssertNotNil(URLCache.shared.cachedResponse(for: request))
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: marker, .value: "synthetic-only", .domain: "synthetic-reset.example.invalid", .path: "/", .expires: Date().addingTimeInterval(3600)
        ]))
        HTTPCookieStorage.shared.setCookie(cookie)
        XCTAssertTrue(HTTPCookieStorage.shared.cookies?.contains(where: { $0.name == marker }) == true)
        let webCookies = WKWebsiteDataStore.default().httpCookieStore
        await withCheckedContinuation { continuation in
            webCookies.setCookie(cookie) { continuation.resume() }
        }
        let beforeWebCookies = await cookies(in: webCookies)
        XCTAssertTrue(beforeWebCookies.contains(where: { $0.name == marker }))

        try await AppReset.forgetLoginAndPreferences()

        for query in [authQuery, gmailQuery] {
            XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, nil), errSecItemNotFound)
        }
        XCTAssertNil(BankConfiguration.load())
        XCTAssertEqual(SecItemCopyMatching(unrelatedQuery as CFDictionary, nil), errSecSuccess)
        for folder in folders { XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path)) }
        XCTAssertNil(UserDefaults.standard.object(forKey: "service-tests-reset-marker"))
        XCTAssertNil(UserDefaults.standard.object(forKey: "openShopping"))
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "bankAccessPaused"))
        XCTAssertNil(URLCache.shared.cachedResponse(for: request))
        XCTAssertFalse(HTTPCookieStorage.shared.cookies?.contains(where: { $0.name == marker }) == true)
        let afterWebCookies = await cookies(in: webCookies)
        XCTAssertFalse(afterWebCookies.contains(where: { $0.name == marker }))
    }

    private func seedKeychain(service: String, account: String) throws -> [CFString: Any] {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        var addition = query
        addition[kSecValueData] = Data("synthetic-reset-test-only".utf8)
        addition[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(addition as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Could not seed disposable-simulator Keychain fixture (\(status))"])
        }
        return query
    }

    private func cookies(in store: WKHTTPCookieStore) async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            store.getAllCookies { continuation.resume(returning: $0) }
        }
    }
}
