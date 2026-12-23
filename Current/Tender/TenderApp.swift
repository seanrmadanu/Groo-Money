import SwiftUI
import AppIntents

@main
struct TenderApp: App {
    @State private var auth = AccountAuth()
    @Environment(\.scenePhase) private var phase
    init() { AppNotifications.start() }
    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--ui-testing") && ProcessInfo.processInfo.arguments.contains("--signup-ui-test") {
                    if let key = auth.storageKey { AuthenticatedLedgerView(accountKey: key, auth: auth).id(key) }
                    else { WelcomeLoginView() }
                }
                else if ProcessInfo.processInfo.arguments.contains("--ui-testing") && !ProcessInfo.processInfo.arguments.contains("--auth-startup-test") { UITestLedgerView() }
                else { accountContent }
                #else
                accountContent
                #endif
            }
            .environment(auth).tint(Ink.green)
            #if DEBUG
            .background { TenderTraceProbe() }
            .onChange(of: phase, initial: true) { _, phase in
                switch phase {
                case .active: TenderTrace.point(.active)
                case .inactive: TenderTrace.point(.inactive)
                case .background: TenderTrace.point(.background)
                @unknown default: break
                }
            }
            #endif
            .task {
                TenderTrace.point(.launch)
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--ui-testing") && !ProcessInfo.processInfo.arguments.contains("--auth-startup-test") { return }
                #endif
                await auth.restore()
            }
            .onReceive(NotificationCenter.default.publisher(for: .resetToLogin)) { _ in auth.forgetSession() }
            .onOpenURL { url in
                if url.scheme == "tender", url.host == "quick-actions" || url.host == "shopping" {
                    QuickActionsIntent.open()
                    return
                }
                guard url.scheme == "tender", url.host == "ai-connect",
                      let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "request" })?.value,
                      code.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil else { return }
                UserDefaults.standard.set(code.lowercased(), forKey: "pendingAIConnection")
                NotificationCenter.default.post(name: .openAIConnection, object: nil)
            }
        }
    }
    @ViewBuilder private var accountContent: some View {
        if auth.restoring { LedgerLoadingView() }
        else if let key = auth.storageKey { AuthenticatedLedgerView(accountKey: key, auth: auth).id(key) }
        else { WelcomeLoginView() }
    }
}
#if DEBUG
private struct UITestLedgerView: View {
    @State private var store = LedgerStore()
    var body: some View {
        ZStack { if store.startupReady { RootView() } else { LedgerLoadingView() } }
            .environment(store).task {
                if ProcessInfo.processInfo.arguments.contains("--reset-quick-access-setup") {
                    UserDefaults.standard.removeObject(forKey: QuickActionsIntent.setupKey)
                }
                await store.prepareForHome()
            }
    }
}
#endif
private struct AuthenticatedLedgerView: View {
    @State private var store: LedgerStore
    init(accountKey: String, auth: AccountAuth) { _store = State(initialValue: LedgerStore(accountKey: accountKey, accountAuth: auth)) }
    var body: some View {
        ZStack {
            if store.startupReady { RootView() }
            else { LedgerLoadingView() }
        }.environment(store).task { await store.prepareForHome() }
            // Signed back in to the same account: catch up on what the expired login missed.
            .onChange(of: store.accountAuth?.sessionExpired) { _, expired in
                guard expired == false, store.isSignedInAccount else { return }
                Task { await store.synchronizeCloud(); await store.refreshBank(force: true) }
            }
    }
}

struct ShoppingIntent: AppIntent {
    // Keep the intent identity used by existing Back Tap shortcuts.
    static var title: LocalizedStringResource = "Open Shopping Mode (Legacy)"
    static var description = IntentDescription("Open the Quick Actions menu from an existing shortcut.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult {
        QuickActionsIntent.open()
        return .result()
    }
}

struct DirectShoppingIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Shopping Mode"
    static var description = IntentDescription("Check a purchase against your category budget and recorded cash.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "openShopping")
        NotificationCenter.default.post(name: .openShopping, object: nil)
        return .result()
    }
}

struct QuickActionsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Quick Actions"
    static var description = IntentDescription("Open the assistant, Shopping Mode, or Track Subscription.")
    static var openAppWhenRun = true
    static let pendingKey = "openQuickActions"
    static let setupKey: String = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") { return "tenderQuickAccessSetupCompleteUITest" }
        #endif
        return "tenderQuickAccessSetupComplete"
    }()

    @MainActor static func open() {
        UserDefaults.standard.set(true, forKey: setupKey)
        UserDefaults.standard.set(true, forKey: pendingKey)
        NotificationCenter.default.post(name: .openQuickActions, object: nil)
    }

    @MainActor func perform() async throws -> some IntentResult {
        Self.open()
        return .result()
    }
}

struct TenderShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WakeNovaIntent(), phrases: ["Wake Nova in \(.applicationName)"], shortTitle: "Wake Nova", systemImageName: "waveform.circle")
        AppShortcut(intent: OpenTenderVoiceIntent(), phrases: ["Open voice mode in \(.applicationName)", "Open the assistant in \(.applicationName)"], shortTitle: "Assistant", systemImageName: "waveform")
        AppShortcut(intent: RunTenderCommandIntent(), phrases: ["Run a command in \(.applicationName)", "Ask \(.applicationName)"], shortTitle: "Run Command", systemImageName: "mic")
        AppShortcut(intent: OpenTenderScreenIntent(), phrases: ["Open \(\.$screen) in \(.applicationName)"], shortTitle: "Open Screen", systemImageName: "arrow.right.circle")
        AppShortcut(intent: QuickActionsIntent(), phrases: ["Open quick actions in \(.applicationName)"], shortTitle: "Quick Actions", systemImageName: "hand.tap")
        AppShortcut(intent: DirectShoppingIntent(), phrases: ["Open shopping mode in \(.applicationName)", "Check my budget in \(.applicationName)"], shortTitle: "Shopping Mode", systemImageName: "basket")
    }
}
extension Notification.Name { static let openShopping = Notification.Name("openShopping") }
extension Notification.Name { static let openQuickActions = Notification.Name("openQuickActions") }

extension Notification.Name { static let resetToLogin = Notification.Name("resetToLogin") }
extension Notification.Name { static let openAIConnection = Notification.Name("openAIConnection") }
