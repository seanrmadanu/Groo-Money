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
                    Button("Scan QR Code", systemImage: "qrcode.viewfinder") { sheet = .scan }.fontWeight(.semibold).accessibilityIdentifier("ai-scan-qr")
                    Button("Enter a Code Instead", systemImage: "number") { sheet = .code }.font(.subheadline).foregroundStyle(Ink.muted).accessibilityIdentifier("ai-enter-code")
                } header: { Text("Connecting from a computer") } footer: { Text("Scan the QR code on the \(AppName.text) page your computer shows.") }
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
                    case .setup(let provider): AIConnectionSetup(provider: provider, review: open) { sheet = .scan }
                    case .scan: AIScanCode(review: open) { sheet = .code }
                    case .code: AICodeEntry(review: open)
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
        return provider == .claude ? "Set up on this phone" : "Needs a computer, once"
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
        guard let pending = store.pendingAIAuthorization else { return }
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
    case setup(AssistantProvider), scan, code, approve(AIAuthorizationRequest)
    var id: String {
        switch self {
        case .setup(let provider): "setup-" + provider.rawValue
        case .scan: "scan"
        case .code: "code"
        case .approve(let request): request.id
        }
    }
}

private struct AIStep<Content: View>: View {
    var number: Int
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(String(number)).font(.headline).frame(width: 32, height: 32).background(Ink.periodControl, in: Circle()).accessibilityLabel("Step \(number)")
            VStack(alignment: .leading, spacing: 6) { Text(title).font(.headline).foregroundStyle(Ink.heading); content }.padding(.top, 4)
        }.padding(.vertical, 6)
    }
}

private struct AIConnectionSetup: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var provider: AssistantProvider
    var review: (String) async -> String?
    var scan: () -> Void
    @State private var help = false
    @State private var typing = false
    var body: some View {
        PaperForm {
            if provider == .claude { claude } else { chatgpt }
            Section {
                Text("Nothing is shared until you tap Allow. \(provider.name) never sees your bank login or card numbers, and it can’t move money.").font(.footnote)
            }
        }.paperForm().navigationTitle("Connect " + provider.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
    @ViewBuilder private var claude: some View {
        Section {
            AIStep(number: 1, title: "Open Claude") { Text("Tap the button below. Sign in to Claude if it asks. The form already has the name and address.").foregroundStyle(Ink.muted) }
            AIStep(number: 2, title: "Tap Add, then Connect") { Text("Claude may show Continue more than once. Keep tapping it until you see a \(AppName.text) page.").foregroundStyle(Ink.muted) }
            AIStep(number: 3, title: "Tap Open \(AppName.text)") { Text("It’s the button on that page. It brings you back here.").foregroundStyle(Ink.muted) }
            AIStep(number: 4, title: "Check the details and tap Allow") { Text("This is where you choose to share your budget.").foregroundStyle(Ink.muted) }
            AIStep(number: 5, title: "Go back to Claude") { Text("The page finishes by itself. Start a chat and paste the test message we give you. If Claude can’t see it, tap +, then Connectors, and turn on \(AppName.text).").foregroundStyle(Ink.muted) }
            Button("Open Claude") { openURL(AIConnectionsClient.addToClaude) }.buttonStyle(PrimaryButton()).padding(.vertical, 6).listRowSeparator(.hidden).accessibilityIdentifier("ai-open-claude")
        }
        Section {
            DisclosureGroup("Something not working?", isExpanded: $help) {
                Text("If the form is empty, copy these into it.").font(.footnote)
                AICopyRow(title: "Name", value: AppName.text)
                AICopyRow(title: "Address", value: AIConnectionsClient.address)
                Text("Free Claude accounts can add one connector like this. Remove the other one first.").font(.footnote)
                Text("With a work or school Claude, the person who runs it has to add \(AppName.text).").font(.footnote)
                ShareLink("Use a Computer Instead", item: AIConnectionsClient.setupPage(.claude))
            }.accessibilityIdentifier("ai-setup-help")
        }
    }
    @ViewBuilder private var chatgpt: some View {
        Section {
            AIStep(number: 1, title: "Send the steps to your computer") { Text("ChatGPT only lets you add \(AppName.text) on its website. Use AirDrop, or email the link to yourself, then open it on the computer.").foregroundStyle(Ink.muted) }
            ShareLink(item: AIConnectionsClient.setupPage(.chatgpt)) { Text("Send to My Computer") }.buttonStyle(PrimaryButton()).padding(.vertical, 6).listRowSeparator(.hidden).accessibilityIdentifier("ai-send-chatgpt")
            AIStep(number: 2, title: "Add \(AppName.text) in ChatGPT") { Text("On that page, click Open ChatGPT Plugins. In ChatGPT, click +, then Add custom MCP server. Copy the name and address from our page, leave sign-in on OAuth, tick the box and click Create as a plugin.").foregroundStyle(Ink.muted) }
            AIStep(number: 3, title: "Scan the QR code") { Text("If ChatGPT shows Continue, keep clicking it. It then opens a \(AppName.text) page with a QR code. Scan it here, or with your iPhone’s Camera.").foregroundStyle(Ink.muted) }
            Button("Scan QR Code", systemImage: "qrcode.viewfinder", action: scan).buttonStyle(PrimaryButton()).padding(.vertical, 6).listRowSeparator(.hidden).accessibilityIdentifier("ai-setup-scan")
            DisclosureGroup("Can’t scan? Enter the code", isExpanded: $typing) { AICodeField(review: review) }.font(.subheadline).accessibilityIdentifier("ai-code-instead")
            AIStep(number: 4, title: "Check the details and tap Allow") { Text("The page on your computer finishes by itself.").foregroundStyle(Ink.muted) }
            AIStep(number: 5, title: "Install it and try it") { Text("Back in ChatGPT, install \(AppName.text). Start a new chat, type @ and choose it. After that it works in ChatGPT on your phone too.").foregroundStyle(Ink.muted) }
        } footer: { Text("Some ChatGPT plans and work accounts don’t allow this. If “Add custom MCP server” isn’t there, yours doesn’t.") }
    }
}

/// Something to paste into a new chat, to see the connection work.
private struct AIPromptRow: View {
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

private struct AICodeField: View {
    var review: (String) async -> String?
    var focusNow = false
    @FocusState private var typing: Bool
    @State private var text = ""
    @State private var busy = false
    @State private var problem: String?
    var body: some View {
        HStack {
            TextField("Code", text: $text, prompt: .hint("ABCD-2345")).font(.title3.monospaced())
                .textInputAutocapitalization(.characters).autocorrectionDisabled().keyboardType(.asciiCapable).submitLabel(.continue)
                .focused($typing).onAppear { if focusNow { typing = true } }
                .onSubmit { Task { await check() } }.accessibilityIdentifier("ai-connection-code")
            // Beside the field, so the keyboard can't cover it.
            Button(busy ? "Checking…" : "Continue") { Task { await check() } }.buttonStyle(.borderless).fontWeight(.semibold)
                .disabled(busy || AIConnectionCode.read(text) == nil).accessibilityIdentifier("ai-review-code")
        }.listRowSeparator(.hidden, edges: .bottom)
        if let problem { Text(problem).font(.footnote).foregroundStyle(Ink.warning).accessibilityIdentifier("ai-code-problem") }
    }
    private func check() async {
        guard !busy else { return }
        guard let code = AIConnectionCode.read(text) else { problem = "The code has 8 letters and numbers, like ABCD-2345."; return }
        busy = true; problem = await review(code); busy = false
    }
}

private struct AIScanCode: View {
    @Environment(\.dismiss) private var dismiss
    var review: (String) async -> String?
    var enterCode: () -> Void
    @State private var busy = false
    @State private var problem: String?
    var body: some View {
        PaperForm {
            Section {
                QRCodeScanner { text in Task { await check(text) } }.listRowSeparator(.hidden)
                if busy { ProgressView("Checking…") }
                else if let problem { Text(problem).font(.footnote).foregroundStyle(Ink.warning).accessibilityIdentifier("ai-scan-problem") }
            } footer: { Text("Point your iPhone at the QR code on the \(AppName.text) page on your computer. The code works for 10 minutes.") }
            Section { Button("Enter a Code Instead", systemImage: "number", action: enterCode).accessibilityIdentifier("ai-scan-enter-code") }
        }.paperForm().navigationTitle("Scan QR Code").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
    private func check(_ text: String) async {
        guard !busy else { return }
        guard let code = AIConnectionCode.scanned(text) else { problem = "That isn’t a \(AppName.text) QR code. Scan the one on the page ChatGPT or Claude opened."; return }
        busy = true; problem = await review(code); busy = false
    }
}

private struct AICodeEntry: View {
    @Environment(\.dismiss) private var dismiss
    var review: (String) async -> String?
    var body: some View {
        PaperForm {
            Section { AICodeField(review: review, focusNow: true) } footer: { Text("It’s the 8 letters and numbers under the QR code on your computer. It works for 10 minutes.") }
        }.paperForm().navigationTitle("Enter a Code").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}

private struct AIConnectionApproval: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AccountAuth.self) private var auth
    @Environment(\.dismiss) private var dismiss
    var request: AIAuthorizationRequest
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
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(Ink.accent).accessibilityHidden(true)
                        Text("Allowed").font(.title2.bold()).foregroundStyle(Ink.heading)
                        Text("Now go back to the \(name) page. It finishes by itself. If you see Continue, tap it.").multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).padding(.vertical, 18).listRowSeparator(.hidden)
                    Button("Done") { dismiss() }.buttonStyle(PrimaryButton()).padding(.vertical, 6).listRowSeparator(.hidden)
                }
                Section(caps: "Then paste this to test it") {
                    AIPromptRow(prompt: canChange ? AIPromptRow.eggs : AIPromptRow.budget)
                    if canChange { Text("Eggs should show up in Groceries in \(AppName.text).").font(.footnote).foregroundStyle(Ink.muted) }
                }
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
                    point("eye", "It can see", "Balances, purchases, budgets, groceries, bills and notes.")
                    if canChange { point("pencil", "It can change", "Purchases, budgets, groceries and bills. Changes save right away and show who made them.") }
                    point("lock", "It never gets", "Your bank login, card numbers or photos. It can’t move money.")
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
    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline).foregroundStyle(Ink.heading); Text(detail).font(.subheadline).foregroundStyle(Ink.muted) }
        } icon: { Image(systemName: symbol).foregroundStyle(Ink.accent) }.padding(.vertical, 4)
    }
    private func allow() async {
        busy = true; defer { busy = false }
        error = nil
        if !store.cloudState.enabled { await store.synchronizeCloud(enabling: true) }
        guard store.cloudConflict == nil else { return } // The screen now asks which budget to keep.
        guard store.cloudState.enabled else { error = store.cloudMessage ?? "Couldn’t save your online copy. Try again."; return }
        do { let _: AIEmptyResponse = try await store.aiClient.call("v3/authorize/" + request.id, method: "POST"); approved = true; finished() }
        catch { self.error = error.localizedDescription }
    }
}
