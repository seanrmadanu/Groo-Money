import SwiftUI
import UIKit

enum SheetRoute: String, Identifiable { case expense, shopping, quickActions, settings, account, recurring, grocery, voice; var id: String { rawValue } }
struct RootView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var tab = 0
    @State private var budgetEditing = false
    @State private var sheet: SheetRoute?
    @State private var voiceInput: TenderVoiceRequest.Input?
    @State private var novaWake: TenderVoiceRequest.Input?
    @State private var embeddedNova: TenderVoiceRequest.Input?
    @State private var novaMessagesPresented = false
    @State private var novaOrigin: CGPoint?
    @State private var dockHeight: CGFloat = 76
    private var showsMenu: Bool { embeddedNova == nil && (tab != 1 || !budgetEditing) }
    @State private var novaCaptureToggle = UUID()
    @State private var voiceRequest = TenderVoiceRequest.shared
    @State private var settingsPath: [SettingsRoute] = []
    @State private var settingsRootID = UUID()
    @State private var settingsAvatar: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        @Bindable var store = store
        ZStack(alignment: .bottom) {
            TabView(selection: $tab) {
                NavigationStack { OverviewView(sheet: $sheet, tab: $tab, avatar: settingsAvatar) }.toolbar(.hidden, for: .tabBar).tag(0)
                NavigationStack { BudgetView(onEditing: { budgetEditing = $0 }) }.toolbar(.hidden, for: .tabBar).tag(1)
                NavigationStack { GroceryView(sheet: $sheet) }.toolbar(.hidden, for: .tabBar).tag(3)
                NavigationStack { ActivityView() }.toolbar(.hidden, for: .tabBar).tag(2)
                NavigationStack(path: $settingsPath) { SettingsView().navigationDestination(for: SettingsRoute.self) { route in
                    switch route {
                    case .profile: ProfileSettingsView()
                    case .aiConnections: AIConnectionsView()
                    case .accounts: AccountForm()
                    case .updates: UpdateSettingsView()
                    case .archive: ArchiveSettingsView()
                    case .backup: BackupSettingsView()
                    case .privacy: PrivacySettingsView()
                    }
                } }.id(settingsRootID).toolbar(.hidden, for: .tabBar).tag(4)
            }
            // The dock floats over full-height pages. Only the scrollable
            // content needs extra room at its end.
            .environment(\.floatingDockHeight, showsMenu || embeddedNova != nil ? dockHeight : 0)
            .environment(\.novaWeaveOrigin, embeddedNova == nil ? nil : novaOrigin)
            .allowsHitTesting(!novaMessagesPresented)
            .accessibilityHidden(novaMessagesPresented)
            if let embeddedNova {
                VoiceModeView(
                    initialRequest: embeddedNova,
                    onHome: { closeNova(); tab = 0 },
                    embeddedMessages: $novaMessagesPresented,
                    embeddedCaptureToggle: novaCaptureToggle,
                    closeInline: closeNova
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if !novaMessagesPresented { dockHeight = height }
                }
                .zIndex(1)
            } else if showsMenu {
                MoneyDock(tab: $tab, novaOrigin: $novaOrigin, nova: activateNova)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = $0 }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("money-dock")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if novaMessagesPresented {
                NovaDock(messagesPresented: $novaMessagesPresented,
                         toggleCapture: { novaCaptureToggle = UUID() },
                         close: closeNova)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("nova-dock")
            }
        }
        .background { PaperBackground() }
        .task(id: store.ledger.profilePhoto?.croppedImage) {
            settingsAvatar = store.ledger.profilePhoto.flatMap { photo in
                ProfilePhotoProcessing.tabIcon(at: store.attachmentURL(photo.croppedImage))
            }
        }
        .sheet(item: $sheet) { route in
            NavigationStack {
                switch route {
                case .expense: ExpenseForm()
                case .shopping: ShoppingView()
                case .quickActions: QuickActionsView()
                case .settings: SettingsView()
                case .account: AccountForm()
                case .recurring: RecurringForm()
                case .grocery: GroceryForm()
                case .voice: VoiceModeView(initialRequest: voiceInput, onHome: { tab = 0; sheet = nil })
                }
            }.environment(store).tint(Ink.green)
        }
        .fullScreenCover(item: $novaWake, onDismiss: {
            openVoiceIfNeeded(); openShoppingIfNeeded(); openQuickActionsIfNeeded(); openAssistantScreenIfNeeded()
        }) { input in
            NavigationStack {
                VoiceModeView(initialRequest: input, onHome: { tab = 0; novaWake = nil })
            }.environment(store).tint(Ink.green)
        }
        .alert("Couldn’t complete this action", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("Dismiss", role: .cancel) {} } message: { Text(store.error ?? "") }
        .onChange(of: store.error) { _, error in if error != nil { TenderTrace.point(.alert, outcome: .failed) } }
        .onOpenURL { url in
            guard url.scheme == "tender", url.host == "bank-link-complete" else { return }
            Task { await store.acceptBankReturn(url) }
        }
        .onChange(of: store.bankNetwork.revision) { _, _ in
            guard phase == .active else { return }
            Task { await store.synchronizeCloud() }
            Task { await store.networkDidChange() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openShopping)) { _ in openShoppingIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: .openQuickActions)) { _ in openQuickActionsIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: .openAIConnection)) { _ in openAIIfNeeded() }
        .onChange(of: phase) { _, phase in
            guard phase == .active else { return }
            openVoiceIfNeeded(); openShoppingIfNeeded(); openQuickActionsIfNeeded(); openAssistantScreenIfNeeded()
            Task { await store.gmail.refresh(store: store) }
            Task { await store.refreshReminders(); await store.synchronizeCloud() }
            Task { await store.networkDidChange() }
        }
        .onAppear {
            voiceRequest.attach(store)
            openVoiceIfNeeded(); openShoppingIfNeeded(); openQuickActionsIfNeeded(); openAIIfNeeded(); openAssistantScreenIfNeeded()
        }
        .onDisappear { voiceRequest.detach(store) }
        .onChange(of: voiceRequest.pending) { _, _ in openVoiceIfNeeded() }
        .onChange(of: store.ledger.assistantScreenRequest) { _, _ in openAssistantScreenIfNeeded() }
        .onChange(of: sheet) { _, route in
            if route == nil {
                voiceInput = nil
                openVoiceIfNeeded()
                openQuickActionsIfNeeded()
                openAssistantScreenIfNeeded()
            }
        }
        .task {
            await store.gmail.refresh(store: store)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(900)) } catch { break }
                if phase == .active { await store.gmail.refresh(store: store) }
            }
        }
        .task {
            await store.refreshReminders()
            await store.refreshBank()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
                if phase == .active { await store.refreshBank() }
            }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
                if phase == .active { await store.synchronizeCloud() }
            }
        }
    }
    private func activateNova() {
        guard embeddedNova == nil else { return }
        novaMessagesPresented = false
        embeddedNova = TenderVoiceRequest.Input(text: "", startsListening: true)
    }

    private func closeNova() {
        novaMessagesPresented = false
        embeddedNova = nil
        openVoiceIfNeeded(); openShoppingIfNeeded(); openQuickActionsIfNeeded(); openAssistantScreenIfNeeded()
    }

    private func openVoiceIfNeeded() {
        guard phase == .active, sheet == nil, embeddedNova == nil,
              novaWake == nil || voiceRequest.pending?.startsListening == true,
              let input = voiceRequest.take() else { return }
        if input.startsListening {
            novaWake = input
        } else {
            voiceInput = input
            sheet = .voice
        }
    }
    private func openShoppingIfNeeded() {
        guard novaWake == nil, embeddedNova == nil else { return }
        if UserDefaults.standard.bool(forKey: "openShopping") { UserDefaults.standard.removeObject(forKey: "openShopping"); sheet = .shopping }
    }
    private func openQuickActionsIfNeeded() {
        guard novaWake == nil, embeddedNova == nil, UserDefaults.standard.bool(forKey: QuickActionsIntent.pendingKey),
              sheet == nil || sheet == .quickActions else { return }
        UserDefaults.standard.removeObject(forKey: QuickActionsIntent.pendingKey)
        sheet = .quickActions
    }
    private func openAIIfNeeded() {
        guard let code = UserDefaults.standard.string(forKey: "pendingAIConnection") else { return }
        UserDefaults.standard.removeObject(forKey: "pendingAIConnection")
        store.pendingAIAuthorization = code
        settingsPath = []; settingsRootID = UUID()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { tab = 4; settingsPath = [.aiConnections] }
    }
    private func openAssistantScreenIfNeeded() {
        guard phase == .active, sheet == nil, novaWake == nil, embeddedNova == nil, let request = store.ledger.assistantScreenRequest,
              let created = request.createdAt, abs(created.timeIntervalSinceNow) < 86_400 else { return }
        let key = "assistant-screen-" + store.root.lastPathComponent
        guard UserDefaults.standard.string(forKey: key) != request.id.uuidString else { return }
        UserDefaults.standard.set(request.id.uuidString, forKey: key)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
            switch request.screen {
            case .home: tab = 0
            case .budgets: tab = 1
            case .groceries: tab = 3
            case .activity: tab = 2
            case .shopping: sheet = .shopping
            case .addPurchase: sheet = .expense
            default:
                let route: SettingsRoute
                switch request.screen {
                case .profile: route = .profile
                case .accounts: route = .accounts
                case .updates: route = .updates
                case .archive: route = .archive
                case .backup: route = .backup
                case .privacy: route = .privacy
                default: route = .aiConnections
                }
                settingsPath = []; settingsRootID = UUID(); tab = 4; settingsPath = [route]
            }
        }
    }
}
struct OverviewView: View {
    @Environment(LedgerStore.self) private var store
    @AppStorage(QuickActionsIntent.setupKey) private var quickAccessReady = false
    @Binding var sheet: SheetRoute?
    @Binding var tab: Int
    let avatar: UIImage?
    @AppStorage("money.hideTour") private var hideTour = false
    private var ledger: Ledger { store.ledger }
    @State private var selectedWalletID: UUID?
    @State private var openAccount: Account?
    private var focusedAccount: Account? { ledger.activeAccounts.first { $0.id == selectedWalletID } ?? ledger.primaryAccount }
    private var recentTransactions: [AccountActivityEntry] { Array(ledger.accountActivity(for: focusedAccount).prefix(4)) }
    @State private var activitySection = 0
    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                HomeHeader(now: context.date, avatar: avatar, tab: $tab) { sheet = .expense }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: 700)
            homeContent
        }
        .foregroundStyle(Ink.green)
        .background { PaperBackground() }
        .navigationTitle("Home")
        .toolbar(.hidden, for: .navigationBar)
    }

    private var homeContent: some View {
        PaperScreen(usesStandardHeader: false) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                HomeProgress(now: context.date, tab: $tab)
            }
            if !hideTour {
                HStack(spacing: 0) {
                    NavigationLink { ExploreTenderView(sheet: $sheet) } label: {
                        Label("What makes MoneyApp different ›", systemImage: "sparkles")
                            .font(.footnote.bold()).padding(.leading, 13)
                    }
                    Button { hideTour = true } label: {
                        Image(systemName: "xmark").font(.caption.bold()).frame(width: 40, height: 40)
                    }.accessibilityLabel("Dismiss")
                }.buttonStyle(.plain).background(Ink.accent.opacity(0.18), in: Capsule())
                    .overlay { Capsule().stroke(Ink.line.opacity(0.7)).allowsHitTesting(false) }
            }
            Text("ACCOUNTS").font(.caption.bold()).tracking(1.2).foregroundStyle(Ink.muted)
            if ledger.isDemo { Label("Sample ledger · not connected to a bank", systemImage: "sparkle").font(.caption).foregroundStyle(Ink.muted) }
            if store.cloudState.enabled, let message = store.cloudMessage {
                Label(message, systemImage: "icloud.slash").font(.footnote).foregroundStyle(Ink.warning)
            }
            if ledger.activeAccounts.isEmpty {
                VStack(alignment: .leading, spacing: 20) {
                    Label("Add an account or cash wallet", systemImage: "wallet.bifold").font(.title3.weight(.semibold))
                    Button { sheet = .account } label: { Label("Add your first account", systemImage: "plus.circle").frame(minHeight: 44) }
                        .buttonStyle(.plain)
                }.banknoteCard()
            } else if let current = focusedAccount {
                VStack(alignment: .leading, spacing: 10) {
                    LeatherWalletView(accounts: ledger.activeAccounts, initialAccount: current, total: ledger.available,
                        onSelect: { selectedWalletID = $0 }, onOpen: { openAccount = $0 })
                    if ledger.activeAccounts.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(ledger.activeAccounts.prefix(12)) { account in
                                Capsule().fill(Ink.accent.opacity(account.id == current.id ? 1 : 0.35))
                                    .frame(width: account.id == current.id ? 18 : 6, height: 6)
                            }
                        }.frame(maxWidth: .infinity).accessibilityHidden(true)
                    }
                    BankSyncStatusView()
                }
            }
            PaperCard {
                Picker("Activity", selection: $activitySection) {
                    Text("Transactions").tag(0)
                    Text("Subscriptions").tag(1)
                }.pickerStyle(.segmented).accessibilityIdentifier("home-activity-switch")
                if activitySection == 0 {
                    if recentTransactions.isEmpty {
                        Text("No transactions yet.").font(.subheadline).foregroundStyle(Ink.muted)
                    } else {
                        PaperRows(items: recentTransactions) { transaction in
                            NavigationLink {
                                switch transaction {
                                case .bank(let bank): ReviewBankPurchase(transaction: bank)
                                case .manual(let expense): ExpenseDetail(expense: expense)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    AccountActivityRow(entry: transaction)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Ink.muted)
                                }.padding(.vertical, 6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    PaperDivider()
                    NavigationLink { BankActivityView(accountID: focusedAccount?.id) } label: {
                        HStack {
                            Text("Show all transactions")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }.accessibilityIdentifier("show-all-bank-transactions")
                } else {
                    Text("Possible subscriptions").font(.headline)
                    let suggestions = Array(ledger.possibleSubscriptions(for: focusedAccount).prefix(4))
                    if suggestions.isEmpty {
                        Text("No possible subscriptions found yet.").font(.subheadline).foregroundStyle(Ink.muted)
                    }
                    PaperRows(items: suggestions) { suggestion in
                        HStack(spacing: 14) {
                            MerchantBadge(name: suggestion.merchant, logoURL: suggestion.logoURL)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(suggestion.merchant).font(.subheadline.weight(.semibold))
                                Text("\(suggestion.cycle.rawValue) · \(suggestion.occurrences) similar charges").font(.caption).foregroundStyle(Ink.muted)
                            }
                            Spacer()
                            Text(Money.format(suggestion.amount)).font(.subheadline)
                        }.frame(minHeight: 48)
                    }
                    Text("Based on repeated charges. These are suggestions to review.").font(.caption).foregroundStyle(Ink.muted)
                    PaperDivider()
                    NavigationLink { PossibleSubscriptionsView(accountID: focusedAccount?.id) } label: {
                        HStack { Text("Show all possible subscriptions"); Spacer(); Image(systemName: "chevron.right") }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                }
            }
            PaperCard {
                Label("Quick Access Shortcuts", systemImage: "hand.tap")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Text("Open Shopping Mode, talk to Nova, or track a subscription from one shortcut. Use Back Tap or ask Siri for Quick Actions.")
                    .font(.subheadline).foregroundStyle(Ink.muted)
                PaperDivider()
                if quickAccessReady {
                    Label("Setup complete", systemImage: "checkmark.circle.fill")
                        .font(.subheadline).foregroundStyle(Ink.green)
                        .accessibilityIdentifier("quick-access-complete")
                    NavigationLink {
                        ExploreTenderView(sheet: $sheet)
                    } label: { Label("Explore the app", systemImage: "arrow.right").frame(minHeight: 44) }
                    .font(.subheadline.weight(.semibold)).accessibilityIdentifier("explore-tender")
                } else {
                    NavigationLink {
                        ShortcutSettingsView(onTryShopping: { sheet = .shopping })
                    } label: { Label("Set up", systemImage: "arrow.right").frame(minHeight: 44) }
                    .font(.subheadline.weight(.semibold)).accessibilityIdentifier("setup-quick-access")
                }
            }
        }
        .navigationDestination(isPresented: Binding(get: { openAccount != nil }, set: { if !$0 { openAccount = nil } })) { if let account = openAccount { AccountDetailView(accountID: account.id) } }

        .pullToRefresh(.accounts)
    }
}

private struct MoneyDock: View {
    @Binding var tab: Int
    @Binding var novaOrigin: CGPoint?
    let nova: () -> Void
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    private func item(_ id: Int, _ name: String, _ icon: String) -> some View {
        Button { tab = id } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).symbolVariant(tab == id ? .fill : .none).font(.title3).frame(height: 25)
                Text(name).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.65)
            }.frame(maxWidth: .infinity, minHeight: 56)
                 .background {
                    if tab == id {
                        Capsule().fill(Ink.accent.opacity(0.28))
                            .matchedGeometryEffect(id: "selection", in: selection)
                    }
                }.contentShape(Rectangle())
        }.accessibilityLabel(name).accessibilityAddTraits(tab == id ? .isSelected : [])
    }
    var body: some View {
        HStack(spacing: 0) {
            item(0, "Home", "square.grid.2x2")
            item(1, "Budgets", "chart.pie")
            item(3, "Groceries", "basket")
            item(2, "Activity", "chart.xyaxis.line")
            Button(action: nova) {
                VStack(spacing: 3) {
                    AssistantOrb(size: 29, isPlaying: false).frame(height: 25)
                        .onGeometryChange(for: CGPoint.self) { proxy in
                            let frame = proxy.frame(in: .global)
                            return CGPoint(x: frame.midX, y: frame.midY)
                        } action: { novaOrigin = $0 }
                    Text("Nova").font(.caption2.bold())
                }.frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }.accessibilityLabel("Nova").accessibilityIdentifier("open-voice")
                .accessibilityHint("Open Nova")
        }.buttonStyle(.plain).foregroundStyle(Ink.green).padding(5)
            .animation(reduced ? nil : .snappy(duration: 0.32), value: tab)
            .dockGlass(Capsule(), solid: solid)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
            .frame(maxWidth: 550).padding(.horizontal, 12).padding(.vertical, 5)
    }
}

private struct NovaDock: View {
    @Binding var messagesPresented: Bool
    let toggleCapture: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var solid

    private func item(_ name: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.title3.weight(.semibold)).frame(height: 25)
                Text(name).font(.caption2.bold())
            }.frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
        }.accessibilityLabel(name)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggleCapture) {
                VStack(spacing: 3) {
                    AssistantOrb(size: 29, isPlaying: true).frame(height: 25)
                    Text("Nova").font(.caption2.bold())
                }.frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }
            .accessibilityLabel("Nova")
            .accessibilityHint("Start or stop listening")
            .accessibilityIdentifier("nova-capture-toggle")
            item("Message", icon: messagesPresented ? "bubble.left.fill" : "bubble.left") {
                messagesPresented.toggle()
            }
            .accessibilityIdentifier("nova-message-toggle")
            .accessibilityAddTraits(messagesPresented ? .isSelected : [])
            item("Close", icon: "xmark") { close() }
                .accessibilityIdentifier("nova-close")
        }
        .buttonStyle(.plain).foregroundStyle(Ink.green).padding(5)
        .dockGlass(Capsule(), solid: solid)
        .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
        .frame(maxWidth: 550).padding(.horizontal, 12).padding(.vertical, 5)
    }
}

private struct HomeHeader: View {
    @Environment(AccountAuth.self) private var auth
    @Environment(LedgerStore.self) private var store
    let now: Date
    let avatar: UIImage?
    @Binding var tab: Int
    let add: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var solid

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: now)
        let period = hour < 12 ? "morning" : hour < 18 ? "afternoon" : "evening"
        let name = (store.ledger.profileName ?? auth.profile?.displayName)?.split(separator: " ").first
        return "Good " + period + (name.map { ", " + String($0) } ?? "")
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(now, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.muted)
                Text(greeting).font(.title2.bold()).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
            }
            Spacer()
            Button(action: add) {
                Image(systemName: "plus").font(.headline).frame(width: 44, height: 44)
                .moneyGlass(Circle(), interactive: true, solid: solid)
            }.accessibilityLabel("Add manual expense").accessibilityIdentifier("Record Purchase")
            Button { tab = 4 } label: {
                Group {
                    if let avatar { Image(uiImage: avatar).resizable().scaledToFill() }
                    else { Image(systemName: "person.crop.circle.badge.gearshape").font(.title) }
                }.frame(width: 44, height: 44).clipShape(Circle())
                .moneyGlass(Circle(), interactive: true, solid: solid)
            }.accessibilityLabel("Settings")
        }.buttonStyle(.plain)
    }
}

private struct HomeProgress: View {
    @Environment(LedgerStore.self) private var store
    let now: Date
    @Binding var tab: Int

    var body: some View {
        let ledger = store.ledger
        let interval = ledger.month(at: now, calendar: MonthlyBudgetPlan.calendar)
        let plan = ledger.budgetPlan(at: interval.start, now: now)
        let spent = SpendingSummary(entries: ledger.spendingEntries(in: interval)).envelopeTotal
        let ratio = plan.total > 0 ? Double(spent) / Double(plan.total) : 0
        let items = ledger.groceries.filter {
            Calendar.current.isDate($0.purchasedAt ?? $0.plannedAt ?? now, inSameDayAs: now)
        }
        let done = items.filter { $0.checked || $0.purchasedAt != nil }.count
        let bills = ledger.fixedExpenses(at: interval.start)
        let paid = bills.filter { ledger.fixedOutstanding($0, at: interval.start) == 0 }.count
        return HStack(spacing: 0) {
            metric("Budget", plan.total > 0 ? ratio.formatted(.percent.precision(.fractionLength(0))) : "—", ratio, .blue, "chart.pie", 1)
            Divider()
            metric("Groceries", "\(done)/\(items.count)", Double(done) / Double(max(items.count, 1)), .green, "basket", 3)
            Divider()
            metric("Bills paid", "\(paid)/\(bills.count)", Double(paid) / Double(max(bills.count, 1)), .orange, "calendar", 1)
        }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 9).padding(.horizontal, 4)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).stroke(Ink.rule).allowsHitTesting(false) }
    }

    private func metric(_ title: String, _ value: String, _ fraction: Double, _ color: Color, _ symbol: String, _ id: Int) -> some View {
        Button { tab = id } label: {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(value).font(.headline.bold())
                    Text(title).font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                }.lineLimit(1).minimumScaleFactor(0.65)
                ZStack {
                    Circle().stroke(color.opacity(0.18), lineWidth: 4)
                    Circle().trim(from: 0, to: min(max(fraction, 0), 1))
                        .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(color)
                }.frame(width: 25, height: 25).accessibilityHidden(true)
            }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(value)
    }
}

private struct ExploreTenderView: View {
    @Binding var sheet: SheetRoute?

    var body: some View {
        List {
            Section("Quick Actions") {
                Button { sheet = .shopping } label: {
                    Label("Shopping Mode", systemImage: "basket")
                }.accessibilityIdentifier("open-shopping")
                Button { sheet = .voice } label: {
                    Label("Nova", systemImage: "waveform")
                }
                Button { sheet = .quickActions } label: {
                    Label("Open Quick Actions", systemImage: "hand.tap")
                }
            }.paperListRows()
            Section("Tips") {
                NavigationLink { BudgetView() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Plan with envelopes", systemImage: "chart.pie")
                        Text("Give each spending category a share of your monthly budget.")
                            .font(.footnote).foregroundStyle(Ink.muted)
                    }
                }
                NavigationLink { BankActivityView() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Review bank transactions", systemImage: "list.bullet.rectangle")
                        Text("Assign purchases to envelopes to see what’s left to spend.")
                            .font(.footnote).foregroundStyle(Ink.muted)
                    }
                }
            }.paperListRows()
        }.paperForm().navigationTitle("Explore Money App")
    }
}
private struct LeatherWalletView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    let accounts: [Account]
    let initialAccount: Account
    let total: Int64
    let onSelect: (UUID) -> Void
    let onOpen: (Account) -> Void
    @State private var order: [UUID] = []
    @State private var revealed = false
    @State private var lift: CGFloat = 0
    @State private var tilt = 0.0
    @State private var balanceVisible = false
    @State private var cardInFront = false
    @State private var dragX: CGFloat = 0
    @State private var dragY: CGFloat = 0
    @State private var dragAngle = 0.0
    @State private var outgoingID: UUID?
    @State private var placingAtBack = false
    @State private var stackNudge: CGFloat = 0
    @State private var switching = false
    @State private var swipeTask: Task<Void, Never>?
    private var height: CGFloat { textSize.isAccessibilitySize ? 520 : 350 }
    private var deck: [Account] {
        let ids = order.isEmpty ? [initialAccount.id] + accounts.filter { $0.id != initialAccount.id }.map(\.id) : order
        return ids.compactMap { id in accounts.first { $0.id == id } } + accounts.filter { !ids.contains($0.id) }
    }
    var body: some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width - 4, 460)
            let cardHeight: CGFloat = textSize.isAccessibilitySize ? 330 : width * 0.56
            ZStack {
                RoundedRectangle(cornerRadius: 25)
                    .fill(LinearGradient(colors: [Color(red: 0.47, green: 0.28, blue: 0.20), Color(red: 0.22, green: 0.11, blue: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { LeatherGrain().clipShape(RoundedRectangle(cornerRadius: 25)) }
                    .overlay { RoundedRectangle(cornerRadius: 21).inset(by: 6).stroke(.white.opacity(0.16), lineWidth: 1) }
                    .frame(width: width, height: 222)
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 12)
                    .offset(y: 48 + lift * 18)
                ForEach(Array(deck.enumerated()), id: \.element.id) { index, card in
                    deckCard(card, index: index, width: width, height: cardHeight)
                }
                pocket(width: width)
                    .frame(width: width, height: textSize.isAccessibilitySize ? 195 : 168)
                    .shadow(color: .black.opacity(0.22), radius: 5, y: -3)
                    .offset(y: (textSize.isAccessibilitySize ? 106 : 72) + lift * 18)
                    .zIndex(100)
                    .allowsHitTesting(false)
                // Keep controls above the lifted cards as well as the leather pocket.
                walletControls(width: width)
                    .frame(width: width, height: textSize.isAccessibilitySize ? 195 : 168)
                    .offset(y: (textSize.isAccessibilitySize ? 106 : 72) + lift * 18)
                    .zIndex(300)
            }.frame(width: geometry.size.width, height: height)
        }.frame(height: height)
            .task(id: revealed) { await animateReveal() }
            .onChange(of: accounts.map(\.id)) { _, _ in
                order = deck.map(\.id)
                if let current = deck.first { onSelect(current.id) }
                if deck.count < 2 { withAnimation(.spring(duration: 0.25)) { tilt = 0 } }
            }
            .onDisappear {
                swipeTask?.cancel(); switching = false; outgoingID = nil; placingAtBack = false
                dragX = 0; dragY = 0; dragAngle = 0; stackNudge = 0
            }
    }
    private func deckCard(_ card: Account, index: Int, width: CGFloat, height: CGFloat) -> some View {
        let depth = CGFloat(min(index, 3))
        let outgoing = outgoingID == card.id || (outgoingID == nil && index == 0)
        let z = placingAtBack && outgoingID == card.id ? Double(180 - deck.count) : Double(200 - index)
        return WalletCard(account: card,
                                 balanceVisible: (index == 0 || outgoingID == card.id) && balanceVisible)
            .frame(width: width * 0.88, height: height)
            .scaleEffect(1 + lift * 0.025 - depth * 0.025 * lift)
            .rotationEffect(.degrees((index == 0 ? tilt : Double(depth) * 3 * Double(lift)) + (outgoing ? dragAngle : 0)))
            .shadow(color: .black.opacity(0.4), radius: 8 + lift * 10, y: 8 + lift * 8)
            .offset(x: depth * 12 * lift + (outgoing ? dragX : 0) + stackNudge,
                    y: -lift * (textSize.isAccessibilitySize ? 92 : 72) + depth * 7 * lift + (outgoing ? dragY : 0))
            .zIndex(cardInFront ? z : Double(50 - index))
            .opacity(index < 4 || outgoingID == card.id ? 1 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 17))
            .onTapGesture { if revealed && !switching { onOpen(card) } }
            .highPriorityGesture(DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard revealed, deck.count > 1, !switching else { return }
                    dragX = max(-width, min(20, value.translation.width))
                    dragY = value.translation.height * 0.14
                    dragAngle = Double(dragX / width) * 16
                }
                .onEnded { value in
                    guard revealed, deck.count > 1, !switching else { return }
                    if (value.translation.width < -55 || value.predictedEndTranslation.width < -120) && abs(value.translation.width) > abs(value.translation.height) {
                        nextCard(width: width, velocity: min(5, abs(value.predictedEndTranslation.width - value.translation.width) / width))
                    } else {
                        withAnimation(.spring(duration: 0.3, bounce: 0.1)) { dragX = 0; dragY = 0; dragAngle = 0 }
                    }
                })
            .allowsHitTesting(revealed && index == 0 && !switching)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(card.name + ", available balance " + Money.format(card.available))
            .accessibilityIdentifier(index == 0 ? "wallet-front-card" : "wallet-back-card-" + card.id.uuidString)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Open card details. Swipe left for the next card.")
            .accessibilityAction(named: "Next card") { nextCard(width: width) }
            .accessibilityHidden(index != 0 || !revealed)
    }
    private func pocket(width: CGFloat) -> some View {
        LeatherPocket()
            .fill(LinearGradient(colors: [Color(red: 0.49, green: 0.29, blue: 0.21), Color(red: 0.36, green: 0.18, blue: 0.12), Color(red: 0.29, green: 0.13, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { LeatherGrain().clipShape(LeatherPocket()) }
            .overlay { LeatherPocket().stroke(.black.opacity(0.4), lineWidth: 1) }
            .overlay { LeatherPocket().stroke(Color(red: 0.72, green: 0.48, blue: 0.33).opacity(0.6), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 4])).padding(7) }
    }
    private func walletControls(width: CGFloat) -> some View {
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("TOTAL BALANCE").font(.system(.caption2, design: .monospaced).weight(.semibold)).tracking(1.8)
                    Text(Money.format(total)).font(.system(.title2, design: .serif).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("wallet-total-balance")
                Spacer(minLength: 0)
                Button { revealed.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up").rotationEffect(.degrees(revealed ? 180 : 0))
                            .animation(.easeInOut(duration: 0.18), value: revealed)
                        ZStack {
                            Text("Reveal").opacity(revealed ? 0 : 1)
                            Text("Hide").opacity(revealed ? 1 : 0)
                        }.animation(.easeInOut(duration: 0.16), value: revealed)
                    }.font(.subheadline.weight(.semibold)).lineLimit(1)
                        .frame(width: 112, height: 44)
                        .background(.black.opacity(0.22), in: Capsule())
                        .overlay { Capsule().stroke(.white.opacity(0.2), lineWidth: 1) }
                }.buttonStyle(.plain).disabled(switching).accessibilityIdentifier("wallet-reveal")
                    .accessibilityLabel(revealed ? "Hide card" : "Reveal card")
            }
            HStack {
                Text("moneyapp").font(.system(.caption, design: .serif).weight(.semibold)).tracking(3).opacity(0.48)
                Spacer()
                Button { nextCard(width: width) } label: { Label("Next card", systemImage: "arrow.left").font(.caption.weight(.medium)).frame(minHeight: 44) }
                    .buttonStyle(.plain).opacity(revealed && deck.count > 1 ? 1 : 0)
                    .disabled(!revealed || deck.count < 2 || switching).accessibilityIdentifier("wallet-next-card")
                    .accessibilityHidden(!revealed || deck.count < 2)
            }.frame(height: 44)
        }.padding(.horizontal, 22).padding(.top, 25)
            .foregroundStyle(Color(red: 0.98, green: 0.91, blue: 0.81))
    }
    @MainActor private func nextCard(width: CGFloat, velocity: Double = 1) {
        guard revealed, deck.count > 1, !switching else { return }
        let current = deck.map(\.id)
        if reduceMotion {
            order = Array(current.dropFirst()) + [current[0]]
            if let first = order.first { onSelect(first) }
            return
        }
        switching = true; outgoingID = current[0]
        swipeTask?.cancel()
        swipeTask = Task { @MainActor in
            do {
                withAnimation(.interpolatingSpring(mass: 1, stiffness: 260, damping: 29, initialVelocity: velocity)) {
                    dragX = -width * 0.95; dragY = -14; dragAngle = -18
                }
                try await Task.sleep(for: .milliseconds(240))
                var transaction = Transaction(); transaction.disablesAnimations = true
                let rotated = Array(current.dropFirst()) + [current[0]]
                withAnimation(.interpolatingSpring(mass: 1, stiffness: 200, damping: 23, initialVelocity: 0.7)) {
                    placingAtBack = true; order = rotated
                    dragX = 0; dragY = 0; dragAngle = 0; stackNudge = -7
                }
                withTransaction(transaction) { onSelect(rotated[0]) }
                try await Task.sleep(for: .milliseconds(270))
                withAnimation(.spring(duration: 0.28, bounce: 0.2)) { stackNudge = 0 }
                try await Task.sleep(for: .milliseconds(250))
                outgoingID = nil; placingAtBack = false; switching = false
            } catch { switching = false }
        }
    }
    @MainActor private func animateReveal() async {
        if reduceMotion {
            lift = revealed ? 1 : 0; tilt = revealed && deck.count > 1 ? -7 : 0; cardInFront = revealed
            withAnimation(.easeOut(duration: 0.15)) { balanceVisible = revealed }
            return
        }
        if !revealed && lift == 0 { return }
        do {
            if revealed {
                withAnimation(.spring(duration: 0.42, bounce: 0.12)) { lift = 1 }
                try await Task.sleep(for: .milliseconds(180))
                cardInFront = true
                withAnimation(.easeOut(duration: 0.18)) { balanceVisible = true }
                withAnimation(.spring(duration: 0.36, bounce: 0.18)) { tilt = deck.count > 1 ? -7 : 0 }
            } else {
                withAnimation(.easeOut(duration: 0.15)) { balanceVisible = false; tilt = 0 }
                cardInFront = false
                withAnimation(.spring(duration: 0.44, bounce: 0.08)) { lift = 0 }
            }
        } catch { }
    }
}


struct WalletRollingBalance: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var fontSize: CGFloat = 29
    let amount: Int64
    let roll: Bool
    var centered = false
    var banknoteStyle = false
    @State private var progress: CGFloat = 1
    private struct RollKey: Equatable { var amount: Int64; var roll: Bool }
    var body: some View {
        let characters = Array(Money.format(amount))
        GeometryReader { geometry in
            let size = min(fontSize, geometry.size.width / (CGFloat(characters.count) * 0.66))
            let line = size * 1.25
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(characters.enumerated()), id: \.offset) { _, character in
                    if let digit = character.wholeNumberValue, !reduceMotion {
                        let travel = 10 + digit
                        VStack(spacing: 0) {
                            ForEach(0...travel, id: \.self) { index in
                                glyph(String((travel - index) % 10)).frame(width: size * 0.64, height: line)
                            }
                        }.offset(y: -CGFloat(travel) * line * (1 - progress))
                            .frame(width: size * 0.64, height: line, alignment: .top).clipped()
                    } else {
                        glyph(String(character)).frame(width: size * (character.isNumber || character == "$" ? 0.64 : 0.47), height: line)
                    }
                }
            }.font(.system(size: size, weight: banknoteStyle ? .heavy : .medium, design: banknoteStyle ? .rounded : .serif).monospacedDigit())
                .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        }.frame(height: fontSize * 1.25)
            .accessibilityElement(children: .ignore).accessibilityLabel(Money.format(amount))
            .task(id: RollKey(amount: amount, roll: roll)) {
                guard roll else { return }
                var transaction = Transaction(); transaction.disablesAnimations = true
                // The shared cooldown follows the wallet, rather than restarting for each card.
                guard !reduceMotion, store.claimWalletBalanceRoll() else {
                    withTransaction(transaction) { progress = 1 }
                    return
                }
                withTransaction(transaction) { progress = 0 }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.timingCurve(0.16, 0.72, 0.2, 1, duration: 0.72)) { progress = 1 }
            }
    }
    private func glyph(_ value: String) -> some View {
        Text(value).lineLimit(1).fixedSize(horizontal: true, vertical: false).overlay {
            if banknoteStyle {
                Canvas { context, bounds in
                    for y in stride(from: 1.0, to: bounds.height, by: 2.6) {
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: y))
                        line.addLine(to: CGPoint(x: bounds.width, y: y))
                        context.stroke(line, with: .color(Color(red: 0.93, green: 0.96, blue: 0.84)), lineWidth: 0.45)
                    }
                }.mask { Text(value) }
            }
        }
    }
}

private struct WalletCard: View {
    let account: Account
    let balanceVisible: Bool
    private var artwork: CardArtwork? { CardArtworkLibrary.catalog.artwork(for: account) }
    var body: some View {
        ZStack {
            if account.isCash == true {
                CashWalletCard(account: account, balanceVisible: balanceVisible)
            } else if let artwork {
                GeometryReader { geometry in
                    Image(artwork.assetName).resizable().scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .background(.black)
                        .overlay(alignment: .bottomLeading) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(account.bankAccountKey == nil ? "RECORDED AVAILABLE" : "BANK AVAILABLE")
                                    Spacer(minLength: 4)
                                    if let mask = account.bankDetails?.mask { Text("•••• " + mask) }
                                }.font(.system(.caption2, design: .monospaced))
                                WalletRollingBalance(amount: account.available, roll: balanceVisible)
                            }.padding(10).foregroundStyle(.white)
                                .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 10))
                                .padding(10).opacity(balanceVisible ? 1 : 0)
                        }
                }.clipShape(RoundedRectangle(cornerRadius: 17))
            } else {
            cardSurface {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        Text(account.bankDetails?.institutionName ?? account.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Spacer(minLength: 6)
                        Image(systemName: "wave.3.right").font(.caption)
                    }
                    Spacer(minLength: 2)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(account.bankAccountKey == nil ? "RECORDED AVAILABLE" : "BANK AVAILABLE").font(.system(.caption2, design: .monospaced)).tracking(1.3)
                        WalletRollingBalance(amount: account.available, roll: balanceVisible)
                    }.opacity(balanceVisible ? 1 : 0)
                    HStack {
                        Text("PRIMARY").font(.system(.caption2, design: .monospaced)).tracking(2)
                        Spacer()
                        if let mask = account.bankDetails?.mask { Text("•••• " + mask).font(.system(.caption, design: .monospaced)) }
                    }
                }.padding(20)
            }
            }
        }
    }
    private func cardSurface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let palette = WalletCardPalette(institutionColor: account.bankDetails?.institutionPrimaryColor)
        return ZStack {
            LinearGradient(colors: palette.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
            WalletEtching(ink: palette.etching)
            LinearGradient(colors: [palette.etching.opacity(0.12), .clear, palette.etching.opacity(0.035)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            content()
        }.foregroundStyle(palette.foreground)
            .clipShape(RoundedRectangle(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).stroke(palette.foreground.opacity(0.2), lineWidth: 1) }
    }
}

private struct WalletCardPalette {
    var gradient = [Color(red: 0.13, green: 0.22, blue: 0.19), Color(red: 0.035, green: 0.065, blue: 0.055)]
    var foreground = Color(red: 0.95, green: 0.93, blue: 0.85)
    var etching = Color.white

    init(institutionColor: String?) {
        guard let hex = institutionColor, hex.hasPrefix("#"), hex.utf8.count == 7,
              let rgb = UInt32(hex.dropFirst(), radix: 16), rgb <= 0xFFFFFF else { return }
        let red = Double((rgb >> 16) & 255) / 255
        let green = Double((rgb >> 8) & 255) / 255
        let blue = Double(rgb & 255) / 255
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        // At this luminance, black and white have equal contrast. Shade away from the text color.
        let darkText = luminance >= 0.1791287847
        let lightening = darkText ? 0.20 : 0.0
        foreground = darkText ? .black : .white
        etching = darkText ? .white : .black
        gradient = [Color(red: red, green: green, blue: blue),
            Color(red: red * 0.80 + lightening, green: green * 0.80 + lightening, blue: blue * 0.80 + lightening)]
    }
}

private struct LeatherPocket: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        return Path { path in
            path.move(to: CGPoint(x: 0, y: 18))
            path.addQuadCurve(to: CGPoint(x: 20, y: 1), control: .zero)
            path.addLine(to: CGPoint(x: w * 0.22, y: 1))
            path.addCurve(to: CGPoint(x: w * 0.5, y: 22), control1: CGPoint(x: w * 0.33, y: 1), control2: CGPoint(x: w * 0.39, y: 22))
            path.addCurve(to: CGPoint(x: w * 0.78, y: 1), control1: CGPoint(x: w * 0.61, y: 22), control2: CGPoint(x: w * 0.67, y: 1))
            path.addLine(to: CGPoint(x: w - 20, y: 1))
            path.addQuadCurve(to: CGPoint(x: w, y: 18), control: CGPoint(x: w, y: 0))
            path.addLine(to: CGPoint(x: w, y: h - 23))
            path.addQuadCurve(to: CGPoint(x: w - 23, y: h), control: CGPoint(x: w, y: h))
            path.addLine(to: CGPoint(x: 23, y: h))
            path.addQuadCurve(to: CGPoint(x: 0, y: h - 23), control: CGPoint(x: 0, y: h))
            path.closeSubpath()
        }
    }
}

private struct WalletEtching: View {
    let ink: Color
    var body: some View {
        Canvas(rendersAsynchronously: true) { context, size in
            for i in 0..<50 {
                var path = Path()
                let offset = CGFloat(i) * 5
                path.move(to: CGPoint(x: size.width * 0.5 + offset, y: -10))
                path.addCurve(to: CGPoint(x: size.width * 0.3 + offset, y: size.height + 10), control1: CGPoint(x: -offset, y: size.height * 0.55), control2: CGPoint(x: size.width + offset, y: size.height * 0.45))
                context.stroke(path, with: .color(ink.opacity(0.045)), lineWidth: 0.5)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct LeatherGrain: View {
    var body: some View {
        Canvas { context, size in
            for i in 0..<1100 {
                let x = CGFloat((i * 73 + 19) % 997) / 997 * size.width
                let y = CGFloat((i * 137 + 41) % 991) / 991 * size.height
                let dot = CGRect(x: x, y: y, width: i.isMultiple(of: 3) ? 1.5 : 0.7, height: 0.7)
                context.fill(Path(ellipseIn: dot), with: .color(i.isMultiple(of: 2) ? .white.opacity(0.065) : .black.opacity(0.12)))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

// The original banknote surface stays dark green in both appearances. Ink.green
// is a foreground color and becomes pale in Dark Mode, so it cannot be this fill.
private extension View {
    func banknoteCard() -> some View {
        padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Color(red: 0.97, green: 0.96, blue: 0.90))
            .background {
                ZStack {
                    Color(red: 0.08, green: 0.23, blue: 0.18)
                    Engraving(light: true).opacity(0.24)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).inset(by: 7).stroke(.white.opacity(0.22), lineWidth: 0.5))
    }
}
