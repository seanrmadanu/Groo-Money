#if DEBUG && targetEnvironment(simulator)
import Foundation
import UserNotifications

/// Made-up people for trying sign-in, sign-out and switching accounts.
/// Works only in a debug build in the simulator, and only with the --test-accounts
/// launch option. It stands in for Firebase, cloud sync and the bank service, so
/// nothing leaves the Mac. Its files and saved login are separate from the real ones.
@MainActor
enum TestAccounts {
    nonisolated static let isOn = ProcessInfo.processInfo.arguments.contains("--test-accounts")
    nonisolated static let root = URL.documentsDirectory.appending(path: "TenderTestAccounts", directoryHint: .isDirectory)
    struct Person { var id: String; var name: String; var email: String; var password: String }
    static let people = [
        Person(id: "test-avery", name: "Avery Test", email: "avery@example.invalid", password: "avery-test-only"),
        Person(id: "test-jordan", name: "Jordan Test", email: "jordan@example.invalid", password: "jordan-test-only")
    ]
    private struct Member: Codable { var id: String; var name: String; var email: String; var password: String }
    private struct Upload: Decodable { var ledger: Ledger; var expectedRevision: Int }
    private struct Service: Codable {
        var members: [Member] = []
        var clouds: [String: CloudLedgerSnapshot] = [:]
    }
    private static func has(_ option: String) -> Bool { ProcessInfo.processInfo.arguments.contains(option) }
    private static var offline: Bool { has("--test-accounts-offline") }
    /// Stands for a login the service no longer accepts, until the person signs in again.
    private(set) static var expired = has("--test-accounts-expired")
    /// backend/local-ai-server.mjs on this Mac, for trying a whole AI connection.
    static var localAIServer: String? { has("--test-accounts-local-ai") ? "https://localhost:8799" : nil }
    private static var file: URL { root.appending(path: "service.json") }
    private static var service: Service = {
        if has("--test-accounts-reset") { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder.tender.decode(Service.self, from: data) { return saved }
        return newService()
    }()
    private static func newService() -> Service {
        Service(members: people.map { Member(id: $0.id, name: $0.name, email: $0.email, password: $0.password) })
    }
    static func eraseEverything() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        service = newService()
    }
    private static func save() throws { try JSONEncoder.tender.encode(service).write(to: file, options: .atomic) }

    static func prepare() { _ = service }
    static var startsFresh: Bool { has("--test-accounts-reset") }

    // MARK: Sign-in, in Firebase's own request and error format

    static func auth(_ request: URLRequest) async throws -> [String: Any] {
        try await Task.sleep(for: .milliseconds(250))
        if offline { throw URLError(.notConnectedToInternet) }
        let path = request.url?.path ?? ""
        if path.hasSuffix("/token") {
            let form = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            guard !expired, let member = service.members.first(where: { form.contains("refresh-" + $0.id) }) else { throw SignInProblem(code: "TOKEN_EXPIRED") }
            return ["user_id": member.id, "id_token": token(member), "refresh_token": "refresh-" + member.id, "expires_in": "3600"]
        }
        let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
        let email = (body["email"] as? String ?? "").lowercased(), password = body["password"] as? String ?? ""
        if path.hasSuffix("accounts:signUp") {
            guard email.contains("@"), email.contains(".") else { throw SignInProblem(code: "INVALID_EMAIL") }
            guard password.count >= 6 else { throw SignInProblem(code: "WEAK_PASSWORD") }
            guard !service.members.contains(where: { $0.email == email }) else { throw SignInProblem(code: "EMAIL_EXISTS") }
            let member = Member(id: "test-" + UUID().uuidString, name: body["displayName"] as? String ?? "", email: email, password: password)
            service.members.append(member); try save(); expired = false
            return signedIn(member)
        }
        if path.hasSuffix("accounts:signInWithPassword") {
            guard let member = service.members.first(where: { $0.email == email && $0.password == password }) else { throw SignInProblem(code: "INVALID_LOGIN_CREDENTIALS") }
            expired = false
            return signedIn(member)
        }
        if path.hasSuffix("accounts:sendOobCode") { return ["email": email] }
        if path.hasSuffix("accounts:lookup") {
            guard !expired, let member = member(for: body["idToken"] as? String ?? "") else { throw SignInProblem(code: "INVALID_ID_TOKEN") }
            return ["users": [["localId": member.id, "email": member.email, "displayName": member.name, "createdAt": "1609459200000"]]]
        }
        throw SignInProblem(code: "OPERATION_NOT_ALLOWED")
    }
    private static func token(_ member: Member) -> String { "made-up-token-for-the-simulator-only." + member.id }
    private static func member(for token: String) -> Member? { service.members.first { Self.token($0) == token } }
    private static func signedIn(_ member: Member) -> [String: Any] {
        ["localId": member.id, "email": member.email, "displayName": member.name, "idToken": token(member), "refreshToken": "refresh-" + member.id, "expiresIn": "3600"]
    }

    // MARK: Cloud ledger and bank

    static func cloud<T: Decodable>(_ path: String, method: String, body: Data?, token: String?) throws -> T {
        if offline { throw URLError(.notConnectedToInternet) }
        func answer(_ data: Data) throws -> T { try JSONDecoder.tender.decode(T.self, from: data) }
        if path == "health" { return try answer(Data(#"{"configured":true}"#.utf8)) }
        guard let member = member(for: token ?? "") else { throw CloudServiceError(status: 401, message: "Sign in again.") }
        var cloud = service.clouds[member.id] ?? CloudLedgerSnapshot(revision: 0, epoch: 0, connected: false, ledger: nil, events: [])
        if path.hasPrefix("v3/authorize/") { return try answer(JSONEncoder.tender.encode(AIConnectionsFixture.request(String(path.dropFirst("v3/authorize/".count))))) }
        switch (path, method) {
        case ("v3/connections", _): return try answer(Data(#"{"connections":[]}"#.utf8))
        case ("v3/ledger", "GET"): return try answer(JSONEncoder.tender.encode(cloud))
        case ("v3/ledger", "PUT"):
            let upload = try JSONDecoder.tender.decode(Upload.self, from: body ?? Data())
            guard upload.expectedRevision == cloud.revision else { throw CloudServiceError(status: 409, message: "The cloud copy changed.") }
            cloud.ledger = upload.ledger; cloud.connected = true
        case ("v3/ledger", "DELETE"): cloud.ledger = nil; cloud.connected = false
        case ("v3/disconnect", _): cloud.connected = false
        case ("v3/wipe-bank", _): break
        default: throw CloudServiceError(status: 404, message: "Test accounts can’t do this.")
        }
        cloud.revision += 1; service.clouds[member.id] = cloud; try save()
        return try answer(JSONEncoder.tender.encode(cloud))
    }
    static func bank<T: Decodable>(_ route: String, method: String) throws -> T {
        if offline { throw BankError.offline }
        let answer: String
        switch (route, method) {
        case ("v1/hosted-link", "GET"): answer = "{}"
        case ("v1/connections", "GET"): answer = #"{"connections":[]}"#
        case ("v1/connections", "DELETE"): answer = #"{"disconnected":true}"#
        default: throw BankError.message("Banks can’t be connected to a test account.")
        }
        return try JSONDecoder().decode(T.self, from: Data(answer.utf8))
    }

    // MARK: Different data for each person

    /// Used only the first time a person's ledger opens.
    static func firstLedger(scope: String?, uid: String?) -> Ledger? {
        guard let scope, !FileManager.default.fileExists(atPath: root.appending(path: scope).appending(path: "ledger.json").path) else { return nil }
        var ledger = Ledger.empty()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        func grocery(_ name: String) -> GroceryItem { var item = GroceryItem(name: name); item.plannedAt = tomorrow; item.remind = true; return item }
        switch uid {
        case "test-avery":
            ledger.accounts = [Account(name: "Avery Checking", available: 240_000)]
            ledger.expenses = [Expense(merchant: "Avery’s Bakery", amount: 1250, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)]
            ledger.groceries = [grocery("Avery’s apples")]
            ledger.recurring = [RecurringBill(name: "Avery’s gym", amount: 4500, categoryID: ledger.categories[4].id, nextDue: tomorrow)]
            ledger.monthlyBudgetPlans = [MonthlyBudgetPlan.key(for: Date()): MonthlyBudgetPlan(total: 90000)]
        case "test-jordan":
            ledger.accounts = [Account(name: "Jordan Savings", available: 31_055)]
            ledger.expenses = [Expense(merchant: "Jordan’s Books", amount: 4200, categoryID: ledger.categories[2].id, accountID: ledger.accounts[0].id)]
            ledger.groceries = [grocery("Jordan’s juice")]
            ledger.recurring = [RecurringBill(name: "Jordan’s radio", amount: 999, categoryID: ledger.categories[4].id, nextDue: tomorrow)]
            ledger.monthlyBudgetPlans = [MonthlyBudgetPlan.key(for: Date()): MonthlyBudgetPlan(total: 20000)]
        default: return nil
        }
        return ledger
    }
}
#endif
