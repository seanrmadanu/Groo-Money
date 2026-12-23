import SwiftUI
import Security
import CryptoKit
import AuthenticationServices
import UserNotifications

private struct SavedAccountSession: Codable {
    var uid: String
    var email: String
    var token: String
    var refresh: String
    var expires: Date
    var profile: AccountProfileMetadata? = nil
}
private enum AccountSessionKeys {
    static var query: [CFString: Any] {
        #if DEBUG && targetEnvironment(simulator)
        let service = TestAccounts.isOn ? "com.sean.tender.auth.test-accounts" : ProcessInfo.processInfo.arguments.contains("--ui-testing") ? "com.sean.tender.auth.ui-tests" : "com.sean.tender.auth"
        #elseif DEBUG
        let service = ProcessInfo.processInfo.arguments.contains("--ui-testing") ? "com.sean.tender.auth.ui-tests" : "com.sean.tender.auth"
        #else
        let service = "com.sean.tender.auth"
        #endif
        return [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "firebase"]
    }
    static func read() throws -> SavedAccountSession? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing") && arguments.contains("--auth-startup-test") {
            return SavedAccountSession(uid: "isolated-startup-fixture", email: "startup@example.invalid", token: "synthetic-not-a-real-token", refresh: "synthetic-not-a-real-refresh", expires: Date().addingTimeInterval(arguments.contains("--expired-auth-test") ? -3600 : 3600))
        }
        #endif
        var query = query; query[kSecReturnData] = true
        var result: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &result)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let data = result as? Data else { throw BankError.message("Unlock your phone to restore sign-in.") }
        return try JSONDecoder().decode(SavedAccountSession.self, from: data)
    }
    static func save(_ session: SavedAccountSession) throws {
        let data = try JSONEncoder().encode(session)
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let code = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if code == errSecItemNotFound {
            guard SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw BankError.message("Unable to remember your login securely.") }
        } else if code != errSecSuccess { throw BankError.message("Unable to remember your login securely.") }
    }
    static func clear() throws {
        let code = SecItemDelete(query as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw BankError.message("Unlock your phone and retry signing out.") }
    }
}
private final class NoAuthRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor @Observable
final class AccountAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    private(set) var uid: String?
    private(set) var email = ""
    private(set) var restoring = true
    private(set) var busy = false
    private(set) var profileLoading = false
    @ObservationIgnored private var profileWaiters: [CheckedContinuation<Bool, Never>] = []
    var profile: AccountProfileMetadata? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing") && arguments.contains("--profile-settings-test") {
            return AccountProfileMetadata(displayName: "Test Member", memberSince: Date(timeIntervalSince1970: 1_609_502_400))
        }
        #endif
        return session?.profile
    }
    var message: String?
    /// The message is good news, such as a reset email being sent.
    private(set) var messageIsNotice = false
    /// The account service refused the saved login. The ledger stays open; online updates need a new sign-in.
    private(set) var sessionExpired = false
    private var sessionRevision = UUID()
    private var session: SavedAccountSession?
    @ObservationIgnored private var tokenRefreshTask: Task<Void, Error>?
    private var browser: ASWebAuthenticationSession?
    private var configuration: [String: Any] {
        guard let url = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let data = try? Data(contentsOf: url), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["BUNDLE_ID"] as? String == Bundle.main.bundleIdentifier else { return [:] }
        return plist
    }
    var configured: Bool { configuration["API_KEY"] as? String != nil }
    private var googleID: String { configuration["CLIENT_ID"] as? String ?? "" }
    var googleConfigured: Bool {
        let schemes = (Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []).flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        return !googleID.isEmpty && schemes.contains(googleID.split(separator: ".").reversed().joined(separator: "."))
    }
    var storageKey: String? {
        guard let uid else { return nil }
        return SHA256.hash(data: Data(((configuration["PROJECT_ID"] as? String ?? "") + ":" + uid).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func request(_ method: String, _ body: [String: Any]) async throws -> [String: Any] {
        guard let key = configuration["API_KEY"] as? String else { throw BankError.message("Firebase configuration is missing from this build.") }
        let allowed = ["accounts:signUp", "accounts:signInWithPassword", "accounts:sendOobCode", "accounts:signInWithIdp", "accounts:lookup"]
        guard allowed.contains(method) else { throw BankError.message("Invalid sign-in operation.") }
        let url = URL(string: "https://identitytoolkit.googleapis.com/v1/\(method)?key=\(key)")!
        var request = URLRequest(url: url); request.httpMethod = "POST"; request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Bundle.main.bundleIdentifier ?? "", forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }
    private func send(_ request: URLRequest) async throws -> [String: Any] {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") && ProcessInfo.processInfo.arguments.contains("--signup-ui-test") {
            // Completely local synthetic account; never contacts Firebase.
            if request.url?.path.hasSuffix("accounts:signUp") == true,
               let data = request.httpBody, let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let name = body["displayName"] as? String {
                return ["localId": "synthetic-signup-profile", "email": "signup@example.invalid", "idToken": String(repeating: "x", count: 40), "refreshToken": "synthetic-refresh", "expiresIn": "3600", "displayName": name]
            }
            if request.url?.path.hasSuffix("accounts:lookup") == true {
                return ["users": [["localId": "synthetic-signup-profile", "displayName": session?.profile?.displayName ?? "", "createdAt": "1609459200000"]]]
            }
            throw BankError.message("Sign-up UI test: networking disabled.")
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") && ProcessInfo.processInfo.arguments.contains("--auth-startup-test") {
            // A slow account service must never hold the locally saved ledger closed.
            try await Task.sleep(for: .seconds(6))
            throw BankError.offline
        }
        #endif
        #if DEBUG && targetEnvironment(simulator)
        if TestAccounts.isOn { return try await TestAccounts.auth(request) }
        #endif
        let client = URLSession(configuration: .ephemeral, delegate: NoAuthRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await TenderTrace.data(for: request, in: client, operation: request.url?.host == "oauth2.googleapis.com" ? .googleHTTP : .authHTTP)
        guard data.count < 1_000_000, let http = response as? HTTPURLResponse else { throw BankError.message("Unexpected sign-in response.") }
        let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(http.statusCode) else {
            // Google's token service sends the error as plain text; Firebase sends an object.
            throw SignInProblem(code: (result["error"] as? [String: Any])?["message"] as? String ?? result["error"] as? String ?? "")
        }
        return result
    }
    private func accept(_ result: [String: Any], profile: AccountProfileMetadata? = nil) throws {
        guard let uid = result["localId"] as? String, !uid.isEmpty, let token = result["idToken"] as? String,
              let refresh = result["refreshToken"] as? String else { throw BankError.message("The account response was incomplete.") }
        let cached = session?.uid == uid ? session?.profile : nil
        let returned = AccountProfileMetadata(firebaseUser: result)
        let metadata = profile ?? AccountProfileMetadata(displayName: returned.displayName ?? cached?.displayName, memberSince: returned.memberSince ?? cached?.memberSince)
        let account = SavedAccountSession(uid: uid, email: result["email"] as? String ?? "", token: token, refresh: refresh,
                                          expires: Date().addingTimeInterval(Double(result["expiresIn"] as? String ?? "3600") ?? 3600), profile: metadata)
        try AccountSessionKeys.save(account)
        // Someone else signed in without a sign-out first.
        if let previous = self.uid, previous != uid { clearDeviceState() }
        sessionRevision = UUID()
        session = account; email = account.email; self.uid = uid; sessionExpired = false
    }
    func restore() async {
        guard restoring else { return }
        let trace = TenderTrace.begin(.accountRestore)
        var outcome = TenderTraceOutcome.skipped
        busy = true; defer { busy = false; restoring = false; trace.end(outcome) }
        do {
            #if DEBUG && targetEnvironment(simulator)
            if TestAccounts.isOn {
                TestAccounts.prepare()
                if TestAccounts.startsFresh { try AccountSessionKeys.clear(); clearDeviceState() }
            }
            #endif
            guard let saved = try AccountSessionKeys.read() else { return }
            // This identity was verified at sign-in and stored in device-only Keychain.
            // Opening its local ledger needs no network. Remote bank access still
            // requires a current token and server-side UID verification.
            session = saved; uid = saved.uid; email = saved.email
            #if DEBUG && targetEnvironment(simulator)
            if TestAccounts.isOn && TestAccounts.expired { session?.expires = .distantPast }
            #endif
            outcome = .success
        } catch { outcome = .failed; message = "Couldn’t open your saved sign-in. Sign in again. Your saved ledger is still on this iPhone." }
    }
    private func refresh(_ saved: SavedAccountSession) async throws {
        if let tokenRefreshTask { try await tokenRefreshTask.value; return }
        let revision = sessionRevision
        let task = Task { try await performRefresh(saved, revision: revision) }
        tokenRefreshTask = task
        // After an account change, a newer renewal may be stored here.
        defer { if sessionRevision == revision || !task.isCancelled { tokenRefreshTask = nil } }
        do { try await task.value }
        catch let problem as SignInProblem where problem.endsSession && sessionRevision == revision {
            sessionExpired = true
            throw problem
        }
    }
    private func performRefresh(_ saved: SavedAccountSession, revision: UUID) async throws {
        let trace = TenderTrace.begin(.accountRefresh)
        var outcome = TenderTraceOutcome.failed
        defer { trace.end(Task.isCancelled ? .cancelled : outcome) }
        try Task.checkCancellation()
        guard sessionRevision == revision, session?.uid == saved.uid else { throw BankError.message("Sign-in changed. Try again.") }
        guard let key = configuration["API_KEY"] as? String else { throw BankError.message("Firebase setup required.") }
        var request = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(key)")!)
        request.httpMethod = "POST"; request.timeoutInterval = 25
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(Bundle.main.bundleIdentifier ?? "", forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        request.httpBody = form(["grant_type": "refresh_token", "refresh_token": saved.refresh])
        let result = try await send(request)
        guard let uid = result["user_id"] as? String, uid == saved.uid, let token = result["id_token"] as? String,
              let refresh = result["refresh_token"] as? String else { throw BankError.message("Sign in again to continue.") }
        let lookup = try await self.request("accounts:lookup", ["idToken": token])
        guard let user = (lookup["users"] as? [[String: Any]])?.first, user["localId"] as? String == uid,
              user["disabled"] as? Bool != true else { throw SignInProblem(code: "USER_DISABLED") }
        try Task.checkCancellation()
        guard sessionRevision == revision else { throw BankError.message("Sign-in changed. Try again.") }
        try accept(["localId": uid, "idToken": token, "refreshToken": refresh, "email": user["email"] as? String ?? saved.email, "expiresIn": result["expires_in"] as? String ?? "3600"], profile: AccountProfileMetadata(firebaseUser: user))
        outcome = .success
    }
    @discardableResult func loadProfileIfNeeded(force: Bool = false) async -> Bool {
        if profileLoading && force {
            return await withCheckedContinuation { profileWaiters.append($0) }
        }
        guard !profileLoading, force || profile?.memberSince == nil, let saved = session else { return true }
        var loaded = false
        profileLoading = true
        defer {
            profileLoading = false
            for waiter in profileWaiters { waiter.resume(returning: loaded) }
            profileWaiters.removeAll()
        }
        let revision = sessionRevision
        do {
            if saved.expires.timeIntervalSinceNow < 90 {
                try await refresh(saved)
            } else {
                let result = try await request("accounts:lookup", ["idToken": saved.token])
                guard sessionRevision == revision, var updated = session, updated.uid == saved.uid,
                      let user = (result["users"] as? [[String: Any]])?.first, user["localId"] as? String == saved.uid,
                      user["disabled"] as? Bool != true else { return false }
                updated.profile = AccountProfileMetadata(firebaseUser: user)
                try AccountSessionKeys.save(updated); session = updated
            }
            loaded = true
        } catch let problem as SignInProblem where problem.endsSession && sessionRevision == revision { sessionExpired = true }
        catch { /* Keep cached profile data when the account service is unavailable. */ }
        return loaded
    }
    func bankConfiguration(expectedScope: String, replacing rejectedToken: String? = nil) async throws -> BankConfiguration {
        guard storageKey == expectedScope, let saved = session else { throw BankError.message("Sign in again to connect your bank.") }
        if saved.expires.timeIntervalSinceNow < 90 || rejectedToken == saved.token { try await refresh(saved) }
        guard storageKey == expectedScope, let current = session else { throw BankError.message("Sign-in changed. Open Accounts again.") }
        return BankConfiguration(server: BankConfiguration.accountServer(for: current.email), token: current.token)
    }
    func emailLogin(_ email: String, password: String, create: Bool, name: String = "") async {
        guard !busy else { return }; busy = true; clearMessage(); defer { busy = false }
        do {
            let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if create && (cleaned.isEmpty || cleaned.count > 80 || cleaned.rangeOfCharacter(from: .controlCharacters) != nil) { throw BankError.message("Enter your name to create your profile.") }
            var body: [String: Any] = ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password, "returnSecureToken": true]
            if create { body["displayName"] = cleaned }
            let result = try await request(create ? "accounts:signUp" : "accounts:signInWithPassword", body)
            let returned = AccountProfileMetadata(firebaseUser: result)
            try accept(result, profile: create && returned.displayName == nil ? AccountProfileMetadata(displayName: cleaned, memberSince: returned.memberSince) : nil)
        }
        catch { message = SignInProblem.text(for: error) }
    }
    func resetPassword(_ email: String) async {
        guard !busy else { return }; busy = true; clearMessage(); defer { busy = false }
        do { _ = try await request("accounts:sendOobCode", ["requestType": "PASSWORD_RESET", "email": email.trimmingCharacters(in: .whitespacesAndNewlines)]) }
        // Never reveal whether an email has an account.
        catch let problem as SignInProblem where ["EMAIL_NOT_FOUND", "USER_NOT_FOUND"].contains(problem.code) {}
        catch { message = SignInProblem.text(for: error); return }
        message = "If this email has an account with a password, a reset link is on its way. Check your inbox and spam folder."
        messageIsNotice = true
    }
    func signOut() {
        guard !busy else { return }
        do {
            try AccountSessionKeys.clear()
            forgetSession()
            clearDeviceState()
        } catch { message = error.localizedDescription }
    }
    /// Everything the whole phone shares, so nothing of this person's waits for the next one.
    private func clearDeviceState() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        for key in ["openShopping", QuickActionsIntent.pendingKey, "pendingAIConnection", AppNotifications.pendingKey] { UserDefaults.standard.removeObject(forKey: key) }
        TenderVoiceRequest.shared.clear()
    }
    func clearMessage() { message = nil; messageIsNotice = false }
    func forgetSession() {
        sessionRevision = UUID()
        tokenRefreshTask?.cancel(); tokenRefreshTask = nil
        browser?.cancel(); browser = nil
        session = nil; uid = nil; email = ""; sessionExpired = false
        clearMessage(); TenderVoiceRequest.shared.clear()
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
    private func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw BankError.message("Could not start a secure sign-in.") }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    func googleLogin() async {
        guard !busy else { return }
        clearMessage()
        #if DEBUG && targetEnvironment(simulator)
        if TestAccounts.isOn { message = "Google isn’t part of the test accounts. Use Avery, Jordan or Continue with email."; return }
        #endif
        guard googleConfigured else { message = "Google sign-in isn’t set up in this version of the app."; return }
        busy = true; defer { busy = false; browser = nil }
        do {
            let state = try random(), verifier = try random(), nonce = try random()
            let scheme = googleID.split(separator: ".").reversed().joined(separator: "."), redirect = scheme + ":/oauthredirect"
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            url.queryItems = ["client_id": googleID, "redirect_uri": redirect, "response_type": "code", "scope": "openid email profile", "state": state, "nonce": nonce, "code_challenge": challenge, "code_challenge_method": "S256", "prompt": "select_account"].map { URLQueryItem(name: $0.key, value: $0.value) }
            let callback: URL = try await withCheckedThrowingContinuation { continuation in
                let browser = ASWebAuthenticationSession(url: url.url!, callbackURLScheme: scheme) { url, error in
                    if let url { continuation.resume(returning: url) } else { continuation.resume(throwing: error ?? BankError.message("Sign-in cancelled.")) }
                }
                browser.presentationContextProvider = self; browser.prefersEphemeralWebBrowserSession = true; self.browser = browser
                if !browser.start() { continuation.resume(throwing: BankError.message("Google sign-in could not open.")) }
            }
            let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if query.contains(where: { $0.name == "error" && $0.value == "access_denied" }) { return }
            guard callback.scheme == scheme, query.first(where: { $0.name == "state" })?.value == state,
                  let code = query.first(where: { $0.name == "code" })?.value else { throw BankError.message("Google sign-in could not be verified." ) }
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
            request.httpMethod = "POST"; request.timeoutInterval = 25
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = form(["client_id": googleID, "code": code, "redirect_uri": redirect, "grant_type": "authorization_code", "code_verifier": verifier])
            let result = try await send(request)
            guard let idToken = result["id_token"] as? String else { throw BankError.message("Google did not return a sign-in token.") }
            // Check this request's nonce/client before sending the exact token to
            // Firebase for cryptographic verification. Decoding alone never signs in.
            let parts = idToken.split(separator: ".")
            guard parts.count == 3 else { throw BankError.message("Invalid Google identity response.") }
            let encoded = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            guard let data = Data(base64Encoded: encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4)),
                  let claims = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  claims["nonce"] as? String == nonce, claims["aud"] as? String == googleID else {
                throw BankError.message("Google sign-in did not match this request.")
            }
            // Firebase validates Google's signed identity token; never trust locally decoded claims to establish a session.
            let account = try await self.request("accounts:signInWithIdp", ["requestUri": "http://localhost", "postBody": String(data: form(["id_token": idToken, "providerId": "google.com", "nonce": nonce]), encoding: .utf8)!, "returnSecureToken": true])
            if account["needConfirmation"] as? Bool == true { throw SignInProblem(code: "NEEDS_CONFIRMATION") }
            try accept(account)
        }
        catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin { /* They closed the Google window. */ }
        catch { message = SignInProblem.text(for: error) }
    }
    private func form(_ values: [String: String]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return Data(values.map { ($0.key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }.joined(separator: "&").utf8)
    }
}
