import AppIntents
import SwiftUI

@MainActor @Observable
final class TenderVoiceRequest {
    struct Input: Equatable, Identifiable {
        let id = UUID()
        let text: String
        let startsListening: Bool
        let createdAt = Date()
    }

    static let shared = TenderVoiceRequest()
    private(set) var pending: Input?
    private weak var store: LedgerStore?

    var currentStore: LedgerStore? {
        guard let store, store.startupReady, store.storageHealthy, !store.ledger.isDemo else { return nil }
        if let scope = store.accountScope { return store.accountAuth?.storageKey == scope ? store : nil }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") { return store }
        #endif
        return nil
    }

    func attach(_ store: LedgerStore) { self.store = store }
    func detach(_ store: LedgerStore) { if self.store === store { self.store = nil } }

    func open(_ text: String = "", startsListening: Bool = false) {
        guard text.count <= 1000 else { return }
        pending = Input(text: text, startsListening: startsListening)
    }

    func take() -> Input? {
        defer { pending = nil }
        guard let pending,
              Date().timeIntervalSince(pending.createdAt) < (pending.startsListening ? 20 : 120) else { return nil }
        return pending
    }

    func clear() { pending = nil; store = nil }
}

struct OpenTenderVoiceIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Voice Mode"
    static var description = IntentDescription("Speak or type a Money App command.")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult {
        TenderVoiceRequest.shared.open()
        return .result()
    }
}

struct WakeNovaIntent: AppIntent {
    static var title: LocalizedStringResource = "Wake Nova"
    static var description = IntentDescription("Open Money App and listen for one request.")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult {
        TenderVoiceRequest.shared.open(startsListening: true)
        return .result()
    }
}

struct RunTenderCommandIntent: AppIntent {
    static var title: LocalizedStringResource = "Run a Money App Command"
    static var description = IntentDescription("Open Money App to review a purchase, grocery, budget, or subscription command.")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Command", requestValueDialog: "What would you like to do in Money App?")
    var command: String

    static var parameterSummary: some ParameterSummary { Summary("Run \(\.$command)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        try await run(using: .shared)
    }

    @MainActor func run(using handoff: TenderVoiceRequest) async throws -> some IntentResult & ProvidesDialog {
        guard command.count <= 1000, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceCommandError.invalidValue
        }
        guard let store = handoff.currentStore,
              let parsed = try? VoiceCommand.parse(command),
              let change = try? parsed.change(in: store.ledger),
              change.canSaveFromSiri else {
            handoff.open(command)
            return .result(dialog: "Continue in Money App.")
        }
        try await requestConfirmation(actionName: .continue, dialog: "\(change.title). \(change.detail).")
        try Task.checkCancellation()
        guard handoff.currentStore === store else { throw VoiceCommandError.changed }
        var failure: Error?
        guard store.update({ ledger in
            do { try change.apply(to: &ledger) } catch { failure = error; throw error }
        }) else { throw failure ?? VoiceCommandError.changed }
        await store.refreshReminders()
        return .result(dialog: "Saved in Money App.")
    }
}

struct OpenTenderScreenIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Money App Screen"
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Screen")
    var screen: TenderShortcutScreen

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen)") }

    @MainActor func perform() async throws -> some IntentResult {
        TenderVoiceRequest.shared.open("Open " + screen.rawValue)
        return .result()
    }
}

enum TenderShortcutScreen: String, AppEnum {
    case budgets, groceries, activity, accounts, subscriptions, shopping, transactions, settings, archive, backup, reminders
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Money App Screen"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .budgets: "Budgets", .groceries: "Groceries", .activity: "Activity", .accounts: "Accounts",
        .subscriptions: "Subscriptions", .shopping: "Shopping Mode", .transactions: "Transactions",
        .settings: "Settings", .archive: "Archive", .backup: "Backup", .reminders: "Reminders"
    ]
}
