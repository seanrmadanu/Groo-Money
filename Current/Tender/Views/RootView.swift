import SwiftUI
import UIKit

enum SheetRoute: String, Identifiable { case expense, shopping, quickActions, settings, account, recurring, grocery, voice, subscriptions; var id: String { rawValue } }
struct RootView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var tab = 0
    @State private var budgetEditing = false
    @State private var sheet: SheetRoute?
    @State private var voiceInput: TenderVoiceRequest.Input?
    @State private var novaWake: TenderVoiceRequest.Input?
    @State private var nova = NovaControl()
    @State private var dockHeight: CGFloat = 76
    private var showsMenu: Bool { !nova.idle || tab != 1 || !budgetEditing }
    @State private var voiceRequest = TenderVoiceRequest.shared
    @State private var settingsPath: [SettingsRoute] = []
    @State private var settingsRootID = UUID()
    @State private var settingsAvatar: UIImage?
    @State private var tour = AppTour()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        @Bindable var store = store
        ZStack(alignment: .bottom) {
            TabView(selection: $tab) {
                NavigationStack { OverviewView(sheet: $sheet, tab: $tab, avatar: settingsAvatar) }.toolbar(.hidden, for: .tabBar).tag(0)
                NavigationStack { BudgetView(onEditing: { budgetEditing = $0 }) }.toolbar(.hidden, for: .tabBar).tag(1)
                NavigationStack { GroceryView(sheet: $sheet) }.toolbar(.hidden, for: .tabBar).tag(3)
                NavigationStack { ActivityView() }.toolbar(.hidden, for: .tabBar).tag(2)
                NavigationStack(path: $settingsPath) { SettingsView().environment(tour).navigationDestination(for: SettingsRoute.self) { route in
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
            .environment(\.floatingDockHeight, showsMenu ? dockHeight : 0)
            .environment(\.settingsShortcut, SettingsShortcut(avatar: settingsAvatar) { tab = 4 })
            .accessibilityHidden(tour.active)
            // Below the menu bar, which stays clear so each step can point at it.
            AppTourOverlay(tour: tour, dockHeight: dockHeight)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: tour.stop)
            VStack(spacing: 0) {
                // Always here, so turning voice off keeps the conversation. It draws only Nova's card and chat page.
                VoiceModeView(onHome: { nova.on = false; nova.chat = false; tab = 0 }, nova: nova)
                if showsMenu {
                    MoneyDock(tab: $tab, nova: nova, pointsAtNova: tour.stop == .nova)
                        .allowsHitTesting(!tour.active).accessibilityHidden(tour.active)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = $0 }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("money-dock")
                        .transition(reduceMotion ? .identity : .opacity.animation(.easeOut(duration: 0.2)))
                }
            }
        }
        .background { PaperBackground() }
        // Every color in the app follows this, so greens turn blue while Nova is on.
        .environment(\.paletteMood, nova.on ? .sea : .green)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: nova.on)
        .onChange(of: nova.idle) { _, idle in
            if idle { openVoiceIfNeeded(); openShoppingIfNeeded(); openQuickActionsIfNeeded(); openAssistantScreenIfNeeded(); openNotificationIfNeeded() }
        }
        .onChange(of: tour.stop) { _, stop in
            if stop == .connect { settingsPath = []; settingsRootID = UUID() }
            if stop == nil { UserDefaults.standard.set(true, forKey: AppTour.seenKey(store)) }
            tab = stop?.tab ?? 0
        }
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
                case .subscriptions: SubscriptionsView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { sheet = nil } } }
                }
            }.environment(store).tint(Ink.green)
        }
        .fullScreenCover(item: $novaWake, onDismiss: {
            openVoiceIfNeeded(); openShoppingIfNeeded(); openQuickActionsIfNeeded(); openAssistantScreenIfNeeded(); openNotificationIfNeeded()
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
        .onReceive(NotificationCenter.default.publisher(for: .openNotification)) { _ in openNotificationIfNeeded() }
        .onChange(of: phase) { _, phase in
            guard phase == .active else { return }
            openVoiceIfNeeded(); openShoppingIfNeeded(); openQuickActionsIfNeeded(); openAssistantScreenIfNeeded(); openNotificationIfNeeded()
            Task { await store.gmail.refresh(store: store) }
            Task { await store.refreshReminders(); await store.synchronizeCloud() }
            Task { await store.networkDidChange() }
        }
        .onAppear {
            voiceRequest.attach(store)
            openVoiceIfNeeded(); openShoppingIfNeeded(); openQuickActionsIfNeeded(); openAIIfNeeded(); openAssistantScreenIfNeeded(); openNotificationIfNeeded()
            startTourIfNew()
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
                openNotificationIfNeeded()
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
    private func openVoiceIfNeeded() {
        guard phase == .active, sheet == nil, nova.idle,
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
        guard novaWake == nil, nova.idle else { return }
        if UserDefaults.standard.bool(forKey: "openShopping") { UserDefaults.standard.removeObject(forKey: "openShopping"); sheet = .shopping }
    }
    private func openQuickActionsIfNeeded() {
        guard novaWake == nil, nova.idle, UserDefaults.standard.bool(forKey: QuickActionsIntent.pendingKey),
              sheet == nil || sheet == .quickActions else { return }
        UserDefaults.standard.removeObject(forKey: QuickActionsIntent.pendingKey)
        sheet = .quickActions
    }
    private func openNotificationIfNeeded() {
        guard sheet == nil, novaWake == nil, nova.idle, let kind = AppNotifications.takePending() else { return }
        switch kind {
        case .bill: sheet = .subscriptions
        case .shopping: withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { tab = 3 }
        }
    }
    /// Waits for another launch if something was already asked for, such as finishing an AI connection.
    private func startTourIfNew() {
        guard sheet == nil, novaWake == nil, nova.idle, tab == 0, !tour.active, AppTour.shouldStart(for: store) else { return }
        Task { await store.checkNotificationPermission() }
        tour.start()
    }
    private func openAIIfNeeded() {
        guard let code = UserDefaults.standard.string(forKey: "pendingAIConnection") else { return }
        UserDefaults.standard.removeObject(forKey: "pendingAIConnection")
        store.pendingAIAuthorization = code
        guard !store.aiBrowserOpen else { return }
        settingsPath = []; settingsRootID = UUID()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { tab = 4; settingsPath = [.aiConnections] }
    }
    private func openAssistantScreenIfNeeded() {
        guard phase == .active, sheet == nil, novaWake == nil, nova.idle, let request = store.ledger.assistantScreenRequest,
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
    @Environment(\.floatingDockHeight) private var dockHeight
    /// Where the wallet starts inside the page. The deep green begins there.
    @State private var horizon: CGFloat = 273
    @State private var scrolled = false
    private static let skyOverlap: CGFloat = 140

    var body: some View {
        homeContent
            .background { HomeEdges() }
            .overlay(alignment: .top) {
                // Keeps the clock and battery readable once the page moves under them.
                Color.clear.frame(height: 0).background(Ink.paper, ignoresSafeAreaEdges: .top)
                    .opacity(scrolled ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
            }
            .foregroundStyle(Ink.green)
            .navigationTitle("Home")
            .toolbar(.hidden, for: .navigationBar)
    }

    private var homeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.section) { homeSections }
                .padding(.horizontal, Gap.card).padding(.top, 10).padding(.bottom, dockHeight + 28)
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
                .background { HomeSky(horizon: horizon + Self.skyOverlap).padding(.top, -Self.skyOverlap).ignoresSafeArea(.container, edges: .horizontal) }
                .coordinateSpace(.named("home-page"))
        }
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 12 } action: { _, moved in
            withAnimation(.easeOut(duration: 0.15)) { scrolled = moved }
        }
        .onAppear { TenderTrace.point(.screen, source: #fileID, line: #line) }
        .navigationDestination(isPresented: Binding(get: { openAccount != nil }, set: { if !$0 { openAccount = nil } })) { if let account = openAccount { AccountDetailView(accountID: account.id) } }
        .pullToRefresh(.accounts)
    }

    private func marksHorizon<V: View>(_ view: V) -> some View {
        view.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("home-page")).minY } action: { horizon = $0 + 12 }
    }

    @ViewBuilder private var homeSections: some View {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                HomeHeader(now: context.date, avatar: avatar, tab: $tab) { sheet = .expense }
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                HomeProgress(now: context.date, tab: $tab)
            }
            if !hideTour {
                HStack(spacing: 0) {
                    NavigationLink { ExploreTenderView(sheet: $sheet) } label: {
                        Label("What makes \(AppName.text) different ›", systemImage: "sparkles")
                            .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7).padding(.leading, 15).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    Button { hideTour = true } label: {
                        Image(systemName: "xmark").font(.caption.bold()).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Dismiss")
                }.buttonStyle(.plain).foregroundStyle(Ink.heading).raisedPill(Capsule())
            }
            Text("ACCOUNTS").font(.footnote.weight(.semibold)).tracking(1).foregroundStyle(SkyInk.muted).padding(.bottom, -8)
            if ledger.isDemo { Label("Sample ledger · not connected to a bank", systemImage: "sparkle").font(.caption).foregroundStyle(SkyInk.muted)
                .padding(.horizontal, 10).padding(.vertical, 5).background(Ink.paper.opacity(0.65), in: Capsule()) }
            if store.accountAuth?.sessionExpired == true { SignInExpiredNotice().padding(Gap.card).background(Ink.card, in: RoundedRectangle(cornerRadius: Round.card)) }
            else if store.cloudState.enabled, let message = store.cloudMessage {
                Label(message, systemImage: "icloud.slash").font(.footnote.weight(.medium)).foregroundStyle(Ink.warning)
                    .padding(Gap.card).background(Ink.card, in: RoundedRectangle(cornerRadius: Round.card))
            }
            if store.remindersAreSilent {
                VStack(alignment: .leading, spacing: Gap.line) {
                    Label("Your reminders can’t reach you yet", systemImage: "bell.slash").font(.subheadline.weight(.semibold))
                    NotificationsOffNote().buttonStyle(.plain).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }.padding(Gap.card).frame(maxWidth: .infinity, alignment: .leading).background(Ink.card, in: RoundedRectangle(cornerRadius: Round.card))
                    .accessibilityElement(children: .contain).accessibilityIdentifier("reminders-silent")
            }
            if ledger.activeAccounts.isEmpty {
                marksHorizon(VStack(alignment: .leading, spacing: 20) {
                    Label("Add an account or cash wallet", systemImage: "wallet.bifold").font(.title3.weight(.semibold))
                    Button { sheet = .account } label: { Label("Add your first account", systemImage: "plus.circle").frame(minHeight: 44) }
                        .buttonStyle(.plain)
                }.walletPanel())
            } else if let current = focusedAccount {
                VStack(alignment: .leading, spacing: 10) {
                    marksHorizon(WalletView(accounts: ledger.activeAccounts, initialAccount: current, primaryID: ledger.primaryAccount?.id, total: ledger.available,
                        onSelect: { selectedWalletID = $0 }, onOpen: { openAccount = $0 }))
                    if ledger.activeAccounts.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(ledger.activeAccounts.prefix(12)) { account in
                                Capsule().fill(OnSea.accent.opacity(account.id == current.id ? 1 : 0.4))
                                    .frame(width: account.id == current.id ? 18 : 6, height: 6)
                            }
                        }.frame(maxWidth: .infinity).accessibilityHidden(true)
                    }
                    BankSyncStatusView(onSea: true)
                }
            }
            PaperCard {
                PaperSegments(title: "Activity", selection: $activitySection, options: [(0, "Transactions"), (1, "Subscriptions")])
                    .accessibilityIdentifier("home-activity-switch")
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
                                }.contentShape(Rectangle())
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
                        HStack(spacing: Gap.item) {
                            MerchantBadge(name: suggestion.merchant, logoURL: suggestion.logoURL)
                            VStack(alignment: .leading, spacing: Gap.line) {
                                Text(suggestion.merchant).font(.subheadline.weight(.semibold))
                                Text("\(suggestion.cycle.rawValue) · \(suggestion.occurrences) similar charges").font(.caption).foregroundStyle(Ink.muted)
                            }
                            Spacer()
                            Text(Money.format(suggestion.amount)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        }.padding(.vertical, Gap.row).frame(minHeight: 44)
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
}

private struct MoneyDock: View {
    @Binding var tab: Int
    let nova: NovaControl
    /// The app tour is talking about Nova.
    var pointsAtNova = false
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    private func item(_ id: Int, _ name: String, _ icon: String, _ tone: Color) -> some View {
        Button { tab = id } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).symbolVariant(tab == id ? .fill : .none).font(.title3).frame(height: 25)
                Text(name).font(.caption2.weight(tab == id ? .bold : .semibold)).lineLimit(1).minimumScaleFactor(0.65)
            }.foregroundStyle(tab == id ? Tone.ink : Ink.green)
                .frame(maxWidth: .infinity, minHeight: 60)
                 .background {
                    if tab == id {
                        Capsule().fill(tone)
                            .matchedGeometryEffect(id: "selection", in: selection)
                    }
                }.contentShape(Rectangle())
        }.accessibilityLabel(name).accessibilityAddTraits(tab == id ? .isSelected : [])
            .accessibilityShowsLargeContentViewer { Label(name, systemImage: icon) }
    }
    var body: some View {
        HStack(spacing: 0) {
            item(0, "Home", "square.grid.2x2", Tone.home)
            item(1, "Budgets", "chart.pie", Tone.budget)
            item(3, "Groceries", "basket", Tone.grocery)
            item(2, "Activity", "chart.xyaxis.line", Tone.activity)
            NovaKey(nova: nova).zIndex(1)
                .overlay { if pointsAtNova { Capsule().strokeBorder(Ink.accent, lineWidth: 2).allowsHitTesting(false) } }
        }.dynamicTypeSize(...DynamicTypeSize.xLarge) // Fixed width, so a long press shows each name large instead.
            .buttonStyle(.plain).foregroundStyle(Ink.green).padding(5)
            .animation(reduced ? nil : .snappy(duration: 0.32), value: tab)
            .dockSurface(Capsule(), solid: solid)
            .shadow(color: Tone.shade, radius: 11, y: 5)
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

    private var firstName: String? {
        (store.ledger.profileName ?? auth.profile?.displayName)?.split(separator: " ").first.map(String.init)
    }

    var body: some View {
        HStack(alignment: .top) {
            HomeGlance(now: now, name: firstName)
            Button(action: add) {
                AddGlyph()
            }.accessibilityLabel("Add manual expense").accessibilityIdentifier("Record Purchase")
            Button { tab = 4 } label: {
                SettingsAvatar(avatar: avatar)
            }.accessibilityLabel("Settings")
        }.buttonStyle(.plain)
    }
}

private struct HomeProgress: View {
    @Environment(\.dynamicTypeSize) private var textSize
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
        return HStack(spacing: 8) {
            metric("Budget", plan.total > 0 ? ratio.formatted(.percent.precision(.fractionLength(0))) : "—", ratio, Tone.budget, "chart.pie", 1)
            metric("Groceries", "\(done)/\(items.count)", Double(done) / Double(max(items.count, 1)), Tone.grocery, "basket", 3)
            metric("Bills paid", "\(paid)/\(bills.count)", Double(paid) / Double(max(bills.count, 1)), Tone.bills, "calendar", 1)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func metric(_ title: String, _ value: String, _ fraction: Double, _ color: Color, _ symbol: String, _ id: Int) -> some View {
        Button { tab = id } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(value).font(.headline).foregroundStyle(Tone.ink)
                    Text(title).font(.caption.weight(.medium)).foregroundStyle(Tone.soft)
                }.lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, alignment: .leading)
                if !textSize.isAccessibilitySize {
                    ToneRing(fraction: fraction, line: 4) {
                        Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.ink)
                    }.frame(width: 30, height: 30).accessibilityHidden(true)
                }
            }.padding(.horizontal, Gap.item).frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity)
                .toneCard(color).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(value)
    }
}

private struct ExploreTenderView: View {
    @Binding var sheet: SheetRoute?

    var body: some View {
        List {
            Section(caps: "Quick Actions") {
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
            Section(caps: "Tips") {
                NavigationLink { BudgetView() } label: {
                    VStack(alignment: .leading, spacing: Gap.line) {
                        Label("Plan with envelopes", systemImage: "chart.pie")
                        Text("Give each spending category a share of your monthly budget.")
                            .font(.footnote).foregroundStyle(Ink.muted)
                    }
                }
                NavigationLink { BankActivityView() } label: {
                    VStack(alignment: .leading, spacing: Gap.line) {
                        Label("Review bank transactions", systemImage: "list.bullet.rectangle")
                        Text("Assign purchases to envelopes to see what’s left to spend.")
                            .font(.footnote).foregroundStyle(Ink.muted)
                    }
                }
            }.paperListRows()
        }.paperForm().navigationTitle("Explore \(AppName.text)")
    }
}
private struct WalletView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    let accounts: [Account]
    let initialAccount: Account
    let primaryID: UUID?
    let total: Int64
    let onSelect: (UUID) -> Void
    let onOpen: (Account) -> Void
    @State private var order: [UUID] = []
    @State private var revealed = false
    /// How far the back cards fan out, and how high the whole deck sits.
    @State private var lift: CGFloat = 0
    @State private var rise: CGFloat = 0
    private static let clearOfPocket: CGFloat = -122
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
    private let cardTop: CGFloat = 12
    private let pocketTop: CGFloat = 100
    @State private var width: CGFloat = 358
    private var cardWidth: CGFloat { width * 0.883 }
    private var cardHeight: CGFloat { textSize.isAccessibilitySize ? 330 : (cardWidth * 0.633).rounded() }
    private var height: CGFloat { cardTop + cardHeight + 64 }
    private var deck: [Account] {
        let ids = order.isEmpty ? [initialAccount.id] + accounts.filter { $0.id != initialAccount.id }.map(\.id) : order
        return ids.compactMap { id in accounts.first { $0.id == id } } + accounts.filter { !ids.contains($0.id) }
    }
    var body: some View {
        // This empty space sets the size, and the wallet is drawn over it. The wallet's own
        // fixed widths can then never hold the page wider than the screen after a turn.
        Color.clear.frame(maxWidth: .infinity).frame(height: height)
            .onGeometryChange(for: CGFloat.self) { min($0.size.width, 460) } action: { width = $0 }
            .overlay(alignment: .top) { wallet }
            .task(id: revealed) { await animateReveal() }
            .onChange(of: accounts.map(\.id)) { _, _ in
                order = deck.map(\.id)
                if let current = deck.first { onSelect(current.id) }
            }
            .onDisappear {
                swipeTask?.cancel(); switching = false; outgoingID = nil; placingAtBack = false
                dragX = 0; dragY = 0; dragAngle = 0; stackNudge = 0
            }
    }
    private var wallet: some View {
        ZStack(alignment: .top) {
            WalletSurface.Back()
                .frame(width: width, height: height - 57)
                .shadow(color: .black.opacity(0.28), radius: 12, y: 8)
                .offset(y: 49)
            ForEach(Array(deck.enumerated()), id: \.element.id) { index, card in
                deckCard(card, index: index)
            }
            WalletSurface.Front()
                .frame(width: width, height: height - 8 - pocketTop)
                .shadow(color: .black.opacity(0.22), radius: 5, y: -3)
                .offset(y: pocketTop)
                .zIndex(100)
                .allowsHitTesting(false)
            // Controls stay above the lifted cards as well as the pocket.
            walletControls.zIndex(300)
        }.frame(height: height, alignment: .top)
    }
    private func deckCard(_ card: Account, index: Int) -> some View {
        let depth = CGFloat(min(index, 3))
        let outgoing = outgoingID == card.id || (outgoingID == nil && index == 0)
        let z = placingAtBack && outgoingID == card.id ? Double(180 - deck.count) : Double(200 - index)
        return WalletCard(account: card,
                                 balanceVisible: (index == 0 || outgoingID == card.id) && balanceVisible,
                                 isPrimary: card.id == primaryID)
            .frame(width: cardWidth, height: cardHeight)
            .overlay { RoundedRectangle(cornerRadius: 17).fill(.black.opacity(index == 0 || outgoing ? 0 : 0.22)).allowsHitTesting(false) }
            .scaleEffect(1 - depth * 0.03 * lift)
            .rotationEffect(.degrees(Double(depth) * 1.6 * Double(lift) + (outgoing ? dragAngle : 0)))
            .shadow(color: .black.opacity(index < 2 ? 0.34 : 0), radius: 7, y: 5)
            .offset(x: depth * 5 * lift + (outgoing ? dragX : 0) + stackNudge,
                    y: cardTop + rise - depth * 6 * lift + (outgoing ? dragY : 0))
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
                        nextCard(velocity: min(5, abs(value.predictedEndTranslation.width - value.translation.width) / width))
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
            .accessibilityAction(named: "Next card") { nextCard() }
            .accessibilityHidden(index != 0 || !revealed)
    }
    private var walletControls: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: Gap.line) {
                Text("TOTAL BALANCE").font(.caption2.weight(.semibold)).tracking(1.4)
                Text(Money.format(total)).font(.title.bold().monospacedDigit()).tracking(-0.7).lineLimit(1).minimumScaleFactor(0.55)
            }.frame(maxWidth: max(0, width - 44 - 124), alignment: .leading)
                .accessibilityElement(children: .combine).accessibilityIdentifier("wallet-total-balance")
                .opacity(revealed ? 0 : 1)
                .offset(x: 22, y: pocketTop + 24)
            WalletStamp().opacity(revealed ? 0 : 1)
                .offset(x: 22, y: height - 8 - 20 - WalletStamp.height).allowsHitTesting(false)
            Button { nextCard() } label: {
                Label("Next card", systemImage: "arrow.left").font(.subheadline.weight(.medium)).lineLimit(1).padding(.horizontal, 14)
                    .frame(height: 36).background(WalletSurface.pill, in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).opacity(revealed && deck.count > 1 ? 1 : 0)
                .disabled(!revealed || deck.count < 2 || switching).accessibilityIdentifier("wallet-next-card")
                .accessibilityHidden(!revealed || deck.count < 2)
                .offset(x: 21, y: height - 58)
            Button { revealed.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up").rotationEffect(.degrees(revealed ? 180 : 0))
                    ZStack {
                        Text("Reveal").opacity(revealed ? 0 : 1)
                        Text("Hide").opacity(revealed ? 1 : 0)
                    }
                }.font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(revealed ? WalletSurface.text : WalletSurface.buttonText)
                    .frame(width: 112, height: revealed ? 36 : 44)
                    .background(revealed ? WalletSurface.pill : WalletSurface.button, in: Capsule())
                    .frame(width: 112, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(switching).accessibilityIdentifier("wallet-reveal")
                .accessibilityLabel(revealed ? "Hide card" : "Reveal card")
                .offset(x: width - 21 - 112, y: revealed ? height - 58 : pocketTop + 27)
        }.frame(width: width, height: height, alignment: .topLeading)
            .foregroundStyle(WalletSurface.text)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: revealed)
    }
    @MainActor private func nextCard(velocity: Double = 1) {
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
            lift = revealed ? 1 : 0; rise = revealed ? -4 : 0; cardInFront = revealed
            withAnimation(.easeOut(duration: 0.15)) { balanceVisible = revealed }
            return
        }
        if !revealed && rise == 0 { return }
        do {
            // Lift clear of the pocket, change sides, then settle.
            if revealed {
                withAnimation(.easeOut(duration: 0.24)) { rise = Self.clearOfPocket }
                try await Task.sleep(for: .milliseconds(220))
                cardInFront = true
                withAnimation(.easeOut(duration: 0.18)) { balanceVisible = true }
                withAnimation(.spring(duration: 0.4, bounce: 0.14)) { rise = -4; lift = 1 }
            } else {
                withAnimation(.easeOut(duration: 0.15)) { balanceVisible = false }
                withAnimation(.easeOut(duration: 0.22)) { rise = Self.clearOfPocket; lift = 0 }
                try await Task.sleep(for: .milliseconds(200))
                cardInFront = false
                withAnimation(.spring(duration: 0.36, bounce: 0.08)) { rise = 0 }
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
            let size = min(fontSize, geometry.size.width / (CGFloat(characters.count) * 0.62))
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
                        glyph(String(character)).frame(width: size * (character.isNumber || character == "$" ? 0.64 : character == "." || character == "," ? 0.32 : 0.47), height: line)
                    }
                }
            }.font(.system(size: size, weight: banknoteStyle ? .heavy : .bold, design: banknoteStyle ? .rounded : .default).monospacedDigit())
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

private extension View {
    /// The empty wallet, shown until there is an account to put in it.
    func walletPanel() -> some View {
        padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(WalletSurface.text)
            .background { WalletSurface.Front() }
    }
}
