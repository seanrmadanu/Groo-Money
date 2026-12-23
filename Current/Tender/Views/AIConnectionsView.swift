import SwiftUI
import UserNotifications

struct AIConnectionsView: View {
    @State private var fixturePendingCount = -1
    @Environment(LedgerStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var connections: [AIConnection] = []
    /// Whether `connections` came from the server. Until then, "Connect" would be a guess.
    @State private var checked = false
    /// Allowed on this phone, while Claude or ChatGPT finishes on its own page.
    @State private var finishing: AssistantProvider?
    @State private var unavailable = false
    @State private var checking = false
    @State private var message: String?
    @State private var sheet: AISheet?
    @State private var stopping = false
    @State private var leaving: AIConnection?
    var body: some View {
        PaperForm {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-testing") && ProcessInfo.processInfo.arguments.contains("--ai-connections-test") && store.cloudState.enabled {
                Button("Add synthetic ChatGPT purchase") { Task { try? AIConnectionsFixture.addPurchase(); await store.synchronizeCloud() } }.accessibilityIdentifier("ai-fixture-purchase")
                Button("Add synthetic Claude fixed expense") { Task { try? AIConnectionsFixture.addFixedExpense(); await store.synchronizeCloud() } }.accessibilityIdentifier("ai-fixture-fixed")
                Button("Add synthetic app changes") { Task { try? AIConnectionsFixture.addAppChanges(); await store.synchronizeCloud() } }.accessibilityIdentifier("ai-fixture-app-settings")
                if ProcessInfo.processInfo.arguments.contains("--ai-reminder-test") {
                    Button("Seed reminder conflict") { Task { do { try await AIConnectionsFixture.seedReminderConflict(store: store) } catch { store.error = error.localizedDescription } } }.accessibilityIdentifier("ai-fixture-reminder-conflict")
                    Button("Check pending test reminders") { Task { fixturePendingCount = await UNUserNotificationCenter.current().pendingNotificationRequests().filter { $0.identifier == "ai-conflict-fixture" }.count } }.accessibilityIdentifier("ai-check-pending-reminders")
                    Text("\(fixturePendingCount) scheduled test reminders").accessibilityIdentifier("ai-pending-count")
                }
            }
            #endif
            AIConflictChoice()
            Section {
                Text("Ask Claude or ChatGPT about your budget, or tell it what you bought. You choose who can see it, and you can stop any time.")
                ForEach([AssistantProvider.claude, .chatgpt], id: \.self) { provider in providerRow(provider) }
                if !store.canConnectAI { Text("Sign in to your \(AppName.text) account first, then connect here.").font(.footnote) }
                else if unavailable {
                    Text("Can’t reach the connection service. Check your internet.").font(.footnote).foregroundStyle(Ink.warning)
                    Button("Try Again") { Task { await refresh() } }.disabled(checking)
                }
                if store.cloudBusy { ProgressView("Updating what your AI can see…") }
                if let warning = store.cloudMessage, store.cloudConflict == nil { Text(warning).font(.footnote).foregroundStyle(Ink.warning) }
                if let message { Text(message).font(.footnote).foregroundStyle(Ink.warning) }
            } footer: { if let other = connections.first(where: { $0.provider == .assistant }) { Text("Also connected: \(other.provider.name)") } }
            if !connections.isEmpty, !store.cloudState.enabled, store.cloudConflict == nil, store.canConnectAI {
                Section {
                    Text("Your AI is connected, but this phone isn’t sharing with it yet. This happens on a new phone or after reinstalling.").font(.subheadline)
                    Button("Share from This Phone") { Task { await store.synchronizeCloud(enabling: true) } }.accessibilityIdentifier("ai-share-phone")
                }
            }
            if store.canConnectAI {
                Section {
                    Menu {
                        ForEach([AssistantProvider.chatgpt, .claude], id: \.self) { provider in
                            Button(provider.name) { sheet = .code(provider) }.accessibilityIdentifier("ai-get-code-" + provider.rawValue)
                        }
                    } label: { Label("Get My Code", systemImage: "number").fontWeight(.semibold) }.accessibilityIdentifier("ai-get-code")
                } header: { Text("Connecting from a computer") } footer: { Text("Only for a computer. Type the code on the \(AppName.text) page that Claude or ChatGPT opens there.") }
            }
            if !connections.isEmpty {
                Section(caps: "Try it out") {
                    AIPromptRow(prompt: AIPromptRow.eggs)
                    AIPromptRow(prompt: AIPromptRow.budget)
                }
            }
            if !store.cloudState.events.isEmpty {
                Section(caps: "Recent AI changes") {
                    ForEach(store.cloudState.events.suffix(20).reversed()) { event in
                        HStack(alignment: .top) { AssistantMark(provider: event.provider); VStack(alignment: .leading) { Text(event.title); Text(event.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Ink.muted) } }
                    }
                }
            }
            if store.cloudState.enabled || !connections.isEmpty {
                Section {
                    Button("Stop Sharing with All AI", role: .destructive) { stopping = true }.accessibilityIdentifier("ai-stop-all")
                } footer: { Text("\(AppName.text) keeps an online copy of your budget so your AI can reach it. Receipt photos and your profile photo stay on this phone.") }
            }
        }.paperForm().navigationTitle("AI Connections").navigationBarTitleDisplayMode(.inline)
            .disabled(store.cloudBusy)
            .task { await refresh(); await openPending() }
            .refreshable {
                await refresh()
                await store.refreshScreen(.ledger)
            }
            .onChange(of: store.pendingAIAuthorization) { _, _ in Task { await openPending() } }
            // People come back from Claude or ChatGPT to this same screen.
            .onChange(of: phase) { _, value in if value == .active, store.canConnectAI { Task { await refreshConnections() } } }
            .task(id: finishing) { await waitToFinish() }
            .confirmationDialog("Stop sharing with all AI?", isPresented: $stopping, titleVisibility: .visible) {
                Button("Stop Sharing", role: .destructive) { Task { await store.disconnectAllAI(); await refreshConnections() } }.accessibilityIdentifier("ai-confirm-stop-all")
                Button("Cancel", role: .cancel) {}
            } message: { Text("Claude and ChatGPT will no longer see or change your budget. Nothing on this phone is removed.") }
            .confirmationDialog("Disconnect \(leaving?.provider.name ?? "")?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible, presenting: leaving) { connection in
                Button("Disconnect", role: .destructive) { Task { await disconnect(connection.provider) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("\($0.provider.name) will no longer see or change your budget. Anything it added stays.") }
            .sheet(item: $sheet) { item in
                NavigationStack {
                    switch item {
                    case .setup(let provider): AIConnectionSetup(provider: provider) { Task { await refreshConnections() } }
                    case .code(let provider): AIComputerCodeView(provider: provider, ask: open) { finishing = $0 }
                    case .approve(let request): AIConnectionApproval(request: request) { finishing = request.provider }
                    }
                }
            }
    }
    @ViewBuilder private func providerRow(_ provider: AssistantProvider) -> some View {
        let connection = connections.last { $0.provider == provider }
        HStack(spacing: 12) {
            AssistantMark(provider: provider, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.name).font(.headline)
                if let status = status(connection, provider) { Text(status).font(.footnote).foregroundStyle(Ink.muted) }
            }
            Spacer()
            if let connection {
                Menu {
                    Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { leaving = connection }.accessibilityIdentifier("ai-disconnect-" + provider.rawValue)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("Connected").fontWeight(.semibold)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    }.foregroundStyle(Ink.accent).fixedSize()
                }.accessibilityLabel("\(provider.name), connected").accessibilityHint("Opens a menu with Disconnect").accessibilityIdentifier("ai-connected-" + provider.rawValue)
            } else if finishing == provider || (checking && !checked) {
                ProgressView().accessibilityLabel(finishing == provider ? "Finishing" : "Checking")
            } else if store.canConnectAI, !checked {
                Button("Check Again") { Task { await refresh() } }.buttonStyle(.borderless).accessibilityIdentifier("ai-check-" + provider.rawValue)
            } else {
                Button("Connect") { sheet = .setup(provider) }.buttonStyle(.borderless).fontWeight(.semibold).disabled(!store.canConnectAI)
                    .accessibilityLabel("Connect \(provider.name)").accessibilityIdentifier("ai-connect-" + provider.rawValue)
            }
        }.padding(.vertical, 4)
    }
    private func status(_ connection: AIConnection?, _ provider: AssistantProvider) -> String? {
        if let connection { return connection.expires.map { "Until \($0.formatted(.dateTime.month(.abbreviated).day()))" } }
        if finishing == provider { return "Finish on the \(provider.name) page" }
        if store.canConnectAI, !checked { return checking ? "Checking…" : "Couldn’t check" }
        return "Set up on this phone"
    }
    /// Allow only gives permission. The connection exists once the AI's own page has finished.
    private func waitToFinish() async {
        guard let provider = finishing else { return }
        for _ in 0..<40 {
            await refreshConnections()
            if Task.isCancelled { return }
            if connections.contains(where: { $0.provider == provider }) { finishing = nil; return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
        }
        finishing = nil
        message = "\(provider.name) hasn’t finished connecting. Go back to its page and wait for it to continue, or start again."
    }
    private func refresh() async {
        checking = true; defer { checking = false }
        do { let health: AIServiceStatus = try await store.aiClient.call("health", authenticated: false); unavailable = !health.configured }
        catch { unavailable = !(error is CancellationError) }
        if store.canConnectAI { await refreshConnections() }
    }
    private func refreshConnections() async {
        do { let result: AIConnectionList = try await store.aiClient.call("v3/connections"); connections = result.connections; checked = true; message = nil }
        catch is CancellationError {}
        catch { if !Task.isCancelled, store.cloudState.enabled || !checked { message = "Couldn’t check your connections. Pull down to try again." } }
    }
    /// Someone who connected the same AI twice expects one Disconnect to end both.
    private func disconnect(_ provider: AssistantProvider) async {
        do {
            for connection in connections where connection.provider == provider {
                let _: AIEmptyResponse = try await store.aiClient.call("v3/connections/" + connection.id, method: "DELETE")
            }
            await refreshConnections()
        } catch { await refreshConnections(); message = error.localizedDescription }
    }
    private func openPending() async {
        // With the in-app browser open, the request is shown on top of its page instead.
        guard !store.aiBrowserOpen, let pending = store.pendingAIAuthorization else { return }
        store.pendingAIAuthorization = nil
        message = await open(pending)
    }
    /// Shows who is asking. Returns what went wrong, if anything did.
    private func open(_ code: String) async -> String? {
        do { sheet = .approve(try await store.aiClient.call("v3/authorize/" + code)); return nil }
        catch { return error.localizedDescription }
    }
}

/// Shown when this phone and the online copy can't be combined safely.
private struct AIConflictChoice: View {
    @Environment(LedgerStore.self) private var store
    @State private var usePhone: Bool?
    @State private var tried = false
    var body: some View {
        if let conflict = store.cloudConflict {
            Section(caps: "Choose which budget to keep") {
                Text("This phone and the online copy have different information. Pick the one to keep. A spare copy of each is saved on this phone first.")
                choice("Keep This Phone’s", store.ledger, true)
                if let online = conflict.ledger { choice("Keep the Online Copy", online, false) }
                if tried, let warning = store.cloudMessage { Text(warning).font(.footnote).foregroundStyle(Ink.warning) }
            }.confirmationDialog(usePhone == false ? "Replace what’s on this phone?" : "Replace the online copy?", isPresented: Binding(get: { usePhone != nil }, set: { if !$0 { usePhone = nil } }), titleVisibility: .visible, presenting: usePhone) { phone in
                Button(phone ? "Keep This Phone’s" : "Keep the Online Copy") { Task { await store.resolveCloudConflict(usePhone: phone); tried = true } }.accessibilityIdentifier("ai-confirm-keep")
                Button("Cancel", role: .cancel) {}
            }
        }
    }
    private func choice(_ title: String, _ ledger: Ledger, _ phone: Bool) -> some View {
        Button { usePhone = phone } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text("^[\(ledger.accounts.count) account](inflect: true), ^[\(ledger.expenses.count) purchase](inflect: true)").font(.footnote).foregroundStyle(Ink.muted)
            }
        }.accessibilityIdentifier(phone ? "ai-keep-phone" : "ai-keep-online")
    }
}

private enum AISheet: Identifiable {
    case setup(AssistantProvider), code(AssistantProvider), approve(AIAuthorizationRequest)
    var id: String {
        switch self {
        case .setup(let provider): "setup-" + provider.rawValue
        case .code(let provider): "code-" + provider.rawValue
        case .approve(let request): request.id
        }
    }
}

/// One step: a few words and a picture. The pictures come from backend/assistant-pictures.mjs.
private struct AIStep: View {
    var number: Int
    var title: String
    var picture: String
    var says: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(String(number)).font(.headline).frame(width: 32, height: 32).background(Ink.periodControl, in: Circle()).accessibilityLabel("Step \(number)")
                Text(title).font(.headline).foregroundStyle(Ink.heading)
            }
            Image("Connect-" + picture).resizable().scaledToFit().frame(maxWidth: 420).frame(maxWidth: .infinity).accessibilityLabel(says)
        }.padding(.vertical, 6).listRowSeparator(.hidden)
    }
}

private struct AIConnectionSetup: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var provider: AssistantProvider
    var connected: () -> Void
    @State private var help = false
    @State private var browsing = false
    @State private var done = false
    var body: some View {
        PaperForm {
            if provider == .claude { claude } else { chatgpt }
            Section {
                Text("Nothing is shared until you tap Allow. \(provider.name) never sees your bank login or card numbers, and it can’t move money. \(AppName.text) can’t see what you type on \(provider.name)’s page.").font(.footnote)
            }
        }.paperForm().navigationTitle("Connect " + provider.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .fullScreenCover(isPresented: $browsing, onDismiss: { if done { dismiss() } }) {
                AIConnectionBrowser(provider: provider) { done = true; connected() }
            }
    }
    private var openPage: some View {
        Button("Open \(provider.name)") { browsing = true }.buttonStyle(PrimaryButton()).padding(.vertical, 6).listRowSeparator(.hidden).accessibilityIdentifier("ai-open-" + provider.rawValue)
    }
    @ViewBuilder private var claude: some View {
        Section {
            openPage
            AIStep(number: 1, title: "Sign in, then tap Add and Connect", picture: "claude", says: "Claude’s form is already filled in. Tap Add, then Connect.")
            AIStep(number: 2, title: "Tap Continue each time you see it", picture: "continue", says: "If Claude shows Continue, tap it each time until a \(AppName.text) page opens.")
            AIStep(number: 3, title: "Tap Open \(AppName.text)", picture: "open", says: "The button on that page shows what will be shared.")
            AIStep(number: 4, title: "Tap Allow", picture: "allow-claude", says: "Check the details, then tap Allow to share your budget.")
            AIStep(number: 5, title: "Test it in a new chat", picture: "test-claude", says: "Ask Claude to add eggs. They show up in Groceries.")
        }
        Section {
            DisclosureGroup("Something not working?", isExpanded: $help) {
                Text("If the form is empty, copy these into it.").font(.footnote)
                AICopyRow(title: "Name", value: AppName.text)
                AICopyRow(title: "Address", value: AIConnectionsClient.address)
                Text("If Claude can’t see your budget, tap + in a chat, then Connectors, and turn on \(AppName.text).").font(.footnote)
                Text("Free Claude accounts can add one connector like this. Remove the other one first.").font(.footnote)
                Text("With a work or school Claude, the person who runs it has to add \(AppName.text).").font(.footnote)
                Button("Open Claude Outside \(AppName.text)") { openURL(AIConnectionsClient.addToClaude) }
                ShareLink("Use a Computer Instead", item: AIConnectionsClient.setupPage(.claude))
            }.accessibilityIdentifier("ai-setup-help")
        }
    }
    @ViewBuilder private var chatgpt: some View {
        Section {
            openPage
            AIStep(number: 1, title: "Sign in, then tap Add", picture: "chatgpt-add", says: "In ChatGPT’s Plugins, tap Add, then Add custom MCP server.")
            AIStep(number: 2, title: "Paste the name and address", picture: "chatgpt-form", says: "The buttons above ChatGPT’s page copy them. Leave Authentication on OAuth.")
            AIStep(number: 3, title: "Tick the box and tap Create", picture: "create", says: "Tap Create as a plugin. If you see Continue, tap it each time.")
            AIStep(number: 4, title: "Tap Open \(AppName.text), then Allow", picture: "allow-chatgpt", says: "Check the details, then tap Allow. ChatGPT’s page finishes by itself.")
            AIStep(number: 5, title: "Install it, then type @", picture: "install", says: "In ChatGPT, install \(AppName.text). In a new chat, type @ and choose it.")
        } footer: { Text("Some ChatGPT plans and work accounts don’t allow this. If “Add custom MCP server” isn’t there, yours doesn’t.") }
        Section {
            DisclosureGroup("Something not working?", isExpanded: $help) {
                AICopyRow(title: "Name", value: AppName.text)
                AICopyRow(title: "Address", value: AIConnectionsClient.address)
                Text("You can also do this on a computer. It asks for a code from Get My Code in AI Connections.").font(.footnote)
                ShareLink("Use a Computer Instead", item: AIConnectionsClient.setupPage(.chatgpt))
            }.accessibilityIdentifier("ai-setup-help")
        }
    }
}

/// Something to paste into a new chat, to see the connection work.
struct AIPromptRow: View {
    static let eggs = "Add eggs to my \(AppName.text) grocery list for today."
    static let budget = "How much can I still spend on groceries this month in \(AppName.text)?"
    var prompt: String
    @State private var copied = false
    var body: some View {
        HStack(spacing: 12) {
            Text(prompt).textSelection(.enabled)
            Spacer(minLength: 0)
            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") { UIPasteboard.general.string = prompt; copied = true }
                .buttonStyle(.borderless).fontWeight(.semibold).fixedSize().accessibilityLabel(copied ? "Copied" : "Copy: \(prompt)").accessibilityIdentifier(prompt == Self.eggs ? "ai-copy-eggs" : "ai-copy-budget")
        }
    }
}

private struct AICopyRow: View {
    var title: String
    var value: String
    @State private var copied = false
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.caption).foregroundStyle(Ink.muted); Text(value).font(.footnote).textSelection(.enabled) }
            Spacer()
            Button(copied ? "Copied" : "Copy") { UIPasteboard.general.string = value; copied = true }.buttonStyle(.borderless).accessibilityLabel("Copy \(title.lowercased())")
        }
    }
}

/// What an AI gets, shown before any yes.
private struct AISharingPoints: View {
    var canChange: Bool
    var body: some View {
        point("eye", "It can see", "Balances, purchases, budgets, groceries, bills and notes.")
        if canChange { point("pencil", "It can change", "Purchases, budgets, groceries and bills. Changes save right away and show who made them.") }
        point("lock", "It never gets", "Your bank login, card numbers or photos. It can’t move money.")
    }
    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline).foregroundStyle(Ink.heading); Text(detail).font(.subheadline).foregroundStyle(Ink.muted) }
        } icon: { Image(systemName: symbol).foregroundStyle(Ink.accent) }.padding(.vertical, 4)
    }
}

private struct AIAllowed: View {
    var name: String
    var canChange: Bool
    var close: () -> Void
    var body: some View {
        Section {
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(Ink.accent).accessibilityHidden(true)
                Text("Allowed").font(.title2.bold()).foregroundStyle(Ink.heading)
                Text("Now go back to the \(name) page. It finishes by itself. If you see Continue, tap it.").multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).padding(.vertical, 18).listRowSeparator(.hidden)
            Button("Done", action: close).buttonStyle(PrimaryButton()).padding(.vertical, 6).listRowSeparator(.hidden)
        }
        Section(caps: "Then paste this to test it") {
            AIPromptRow(prompt: canChange ? AIPromptRow.eggs : AIPromptRow.budget)
            if canChange { Text("Eggs should show up in Groceries in \(AppName.text).").font(.footnote).foregroundStyle(Ink.muted) }
        }
    }
}

private extension LedgerStore {
    /// Turns on sharing if it's off. False when that didn't work, or when the person first has to choose which budget to keep.
    func shareForAI() async -> Bool {
        if !cloudState.enabled { await synchronizeCloud(enabling: true) }
        return cloudConflict == nil && cloudState.enabled
    }
}

/// The code someone types on their computer. Showing it is their yes, so what's shared comes first.
private struct AIComputerCodeView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var provider: AssistantProvider
    /// Shows the Allow screen, for an app nobody has confirmed.
    var ask: (String) async -> String?
    var finished: (AssistantProvider) -> Void
    @State private var code: AIComputerCode?
    @State private var ranOut = false
    @State private var used = false
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        PaperForm {
            if used {
                AIAllowed(name: provider.name, canChange: true) { dismiss() }
            } else if let code {
                Section {
                    VStack(spacing: 14) {
                        Text(ranOut ? "This code has run out" : "Type this on your computer").font(.headline).foregroundStyle(Ink.heading)
                        Text(code.shown).font(.system(size: 44, weight: .semibold, design: .monospaced)).minimumScaleFactor(0.5).lineLimit(1)
                            .opacity(ranOut ? 0.35 : 1).accessibilityLabel(code.code.map(String.init).joined(separator: " ")).accessibilityIdentifier("ai-code")
                        if !ranOut, let expires = code.expires, expires > .now {
                            Text("Works once, for \(Text(timerInterval: Date.now...expires, countsDown: true))").font(.subheadline).monospacedDigit().foregroundStyle(Ink.muted)
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 18).listRowSeparator(.hidden)
                    Label("Never share this code. Only type it on a page you opened yourself.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Ink.warning)
                    if let error { Text(error).font(.footnote).foregroundStyle(Ink.warning) }
                    Button(busy ? "Getting a Code…" : "Get a New Code") { Task { await getCode() } }.accessibilityIdentifier("ai-new-code")
                } footer: { Text("No page asking for a code? On your computer, choose Connect next to \(AppName.text) in \(provider.name).") }
                Section { ShareLink("Send the Steps to My Computer", item: AIConnectionsClient.setupPage(provider)) }
            } else if store.cloudConflict != nil {
                AIConflictChoice()
            } else {
                Section {
                    VStack(spacing: 12) {
                        AssistantMark(provider: provider, size: 54)
                        Text("Let \(provider.name) use your budget?").font(.title2.bold()).foregroundStyle(Ink.heading).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).padding(.vertical, 10).listRowSeparator(.hidden)
                    AISharingPoints(canChange: true)
                }
                Section {
                    Text((store.cloudState.enabled ? "" : "\(AppName.text) will keep an online copy of your budget so \(provider.name) can reach it. ") + "The code connects \(provider.name) as soon as you type it on your computer. You can stop any time in AI Connections.").font(.footnote).listRowSeparator(.hidden)
                    if let error { Text(error).foregroundStyle(Ink.warning).listRowSeparator(.hidden) }
                    Button(busy ? "Getting a Code…" : "Allow and Show Code") { Task { await getCode() } }.buttonStyle(PrimaryButton()).padding(.vertical, 6).listRowSeparator(.hidden).accessibilityIdentifier("ai-show-code")
                }
            }
        }.paperForm().navigationTitle("Code for " + provider.name).navigationBarTitleDisplayMode(.inline)
            .disabled(busy).interactiveDismissDisabled(busy)
            .toolbar { if !used { ToolbarItem(placement: .cancellationAction) { Button(code == nil ? "Cancel" : "Close") { dismiss() }.disabled(busy) } } }
            .task(id: code?.code) { await watch() }
    }
    private func getCode() async {
        busy = true; defer { busy = false }
        error = nil
        guard await store.shareForAI() else {
            if store.cloudConflict == nil { error = store.cloudMessage ?? "Couldn’t save your online copy. Try again." }
            return
        }
        do { code = try await store.aiClient.call("v3/codes", method: "POST", body: JSONEncoder().encode(["provider": provider.rawValue])); ranOut = false }
        catch { self.error = error.localizedDescription }
    }
    /// Notices when the code has been typed on the computer.
    private func watch() async {
        guard let code else { return }
        while !Task.isCancelled {
            do {
                let now: AICodeStatus = try await store.aiClient.call("v3/codes/" + code.code)
                if now.status == "used" { used = true; finished(provider); return }
                if now.status == "approve", let request = now.requestID { error = await ask(request); return }
            } catch let problem as CloudServiceError where problem.status == 404 { ranOut = true; return }
            catch {} // No internet for a moment. The code still works, so keep looking.
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
        }
    }
}

struct AIConnectionApproval: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AccountAuth.self) private var auth
    @Environment(\.dismiss) private var dismiss
    var request: AIAuthorizationRequest
    /// Shown over Claude’s or ChatGPT’s page, which finishes as soon as this closes.
    var overPage = false
    var finished: () -> Void
    @State private var busy = false
    @State private var approved = false
    @State private var error: String?
    private var known: Bool { request.provider != .assistant }
    private var name: String { known ? request.provider.name : request.clientName }
    private var canChange: Bool { request.scopes.contains("ledger.write") }
    var body: some View {
        PaperForm {
            if approved {
                AIAllowed(name: name, canChange: canChange) { dismiss() }
            } else if store.cloudConflict != nil {
                AIConflictChoice()
            } else {
                Section {
                    VStack(spacing: 12) {
                        AssistantMark(provider: request.provider, size: 54)
                        Text("Let \(name) use your budget?").font(.title2.bold()).foregroundStyle(Ink.heading).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).padding(.vertical, 10).listRowSeparator(.hidden)
                    if !known {
                        Label("We can’t confirm who made this app. It will return you to \(request.redirectHost). Allow it only if you just started this.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Ink.warning)
                    }
                    AISharingPoints(canChange: canChange)
                }
                Section {
                    Text((store.cloudState.enabled ? "" : "\(AppName.text) will keep an online copy of your budget so \(name) can reach it. ") + "Only allow this if you just started it. You can stop any time in AI Connections.").font(.footnote).listRowSeparator(.hidden)
                    if let error { Text(error).foregroundStyle(Ink.warning).listRowSeparator(.hidden) }
                    Button(busy ? "Allowing…" : "Allow") { Task { await allow() } }.buttonStyle(PrimaryButton()).padding(.vertical, 6).listRowSeparator(.hidden).accessibilityIdentifier("ai-allow")
                    DisclosureGroup("Details") {
                        LabeledContent("Your account", value: auth.email)
                        LabeledContent("Returns to", value: request.redirectHost)
                        if let domain = request.clientDomain { LabeledContent("Verified as", value: domain) }
                    }.font(.footnote)
                }
            }
        }.paperForm().navigationTitle("Connect " + name).navigationBarTitleDisplayMode(.inline)
            .disabled(busy).interactiveDismissDisabled(busy)
            .toolbar { if !approved { ToolbarItem(placement: .cancellationAction) { Button("Don’t Allow") { dismiss() }.disabled(busy) } } }
    }
    private func allow() async {
        busy = true; defer { busy = false }
        error = nil
        guard await store.shareForAI() else {
            // With a conflict, the screen now asks which budget to keep.
            if store.cloudConflict == nil { error = store.cloudMessage ?? "Couldn’t save your online copy. Try again." }
            return
        }
        do { let _: AIEmptyResponse = try await store.aiClient.call("v3/authorize/" + request.id, method: "POST"); finished(); if overPage { dismiss() } else { approved = true } }
        catch { self.error = error.localizedDescription }
    }
}
