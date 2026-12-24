import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import UserNotifications
enum SettingsRoute: Hashable { case profile, aiConnections, accounts, updates, archive, backup, privacy }

struct SettingsView: View {
    @Environment(AccountAuth.self) private var auth
    @Environment(LedgerStore.self) private var store
    @AppStorage(QuickActionsIntent.setupKey) private var shortcutReady = false
    /// Only the Settings tab can start the tour, because it walks through the other tabs.
    @Environment(AppTour.self) private var tour: AppTour?
    @State private var previewingLoadingScreen = false
    var body: some View {
        let ledger = store.ledger
        let mailboxes = (ledger.subscriptionMailboxes ?? []).count
        PaperForm {
            Section {
                NavigationLink { ProfileSettingsView() } label: { ProfileIdentityHeader() }
                    .accessibilityIdentifier("profile-settings-header")
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 16))
                if auth.sessionExpired { SignInExpiredNotice() }
                #if DEBUG && targetEnvironment(simulator)
                if TestAccounts.isOn { TestAccountsWaiting() }
                #endif
            }.paperListRows()
            Section(caps: "Your money") {
                SettingsRow("Accounts & Cash Wallet", icon: "wallet.bifold", tile: 0x3F7A4E, value: ledger.activeAccounts.isEmpty ? nil : "\(ledger.activeAccounts.count)") { AccountForm() }
                SettingsRow("Bank Updates & Reminders", icon: "arrow.triangle.2.circlepath", tile: 0x6B7336, value: ledger.appPreferences?.remindersEnabled ?? true ? "On" : "Off") { UpdateSettingsView() }
                SettingsRow("Subscription Emails", icon: "envelope", tile: 0x35705F, value: mailboxes == 0 ? "Off" : "\(mailboxes)") { EmailSubscriptionsView() }
            }.paperListRows()
            Section(caps: "Nova & AI") {
                SettingsRow("Hey Nova", icon: "waveform.circle", tile: 0x44695A) { NovaSettingsView() }
                    .accessibilityIdentifier("nova-settings")
                SettingsRow("AI Connections", icon: "sparkles", tile: 0x4E7566, value: store.cloudState.enabled ? "On" : "Off") { AIConnectionsView() }
                    .accessibilityIdentifier("ai-connections-settings")
                SettingsRow("Quick Actions Shortcut", icon: "hand.tap", tile: 0x2C6A64, value: shortcutReady ? nil : "Set up") { ShortcutSettingsView() }
            }.paperListRows()
            Section(caps: "Your data") {
                SettingsRow("Archive", icon: "archivebox", tile: 0x5A6E62, value: ledger.archivedItemCount == 0 ? nil : "\(ledger.archivedItemCount)") { ArchiveSettingsView() }
                SettingsRow("Backup & Restore", icon: "icloud", tile: 0x35705F) { BackupSettingsView() }
                SettingsRow("Privacy & Delete Data", icon: "lock.shield", tile: 0x3A5145) { PrivacySettingsView() }
                if ledger.isDemo { NavigationLink("Review Old Sample Data") { SampleCleanupView() } }
            }.paperListRows()
            Section(caps: "About") {
                if let tour {
                    Button { tour.start() } label: { Label("Take the App Tour", systemImage: "map").labelStyle(SettingsIconStyle(tile: 0x3F7A4E)) }
                        .accessibilityIdentifier("start-app-tour")
                }
                Button { previewingLoadingScreen = true } label: { Label("Preview Loading Screen", systemImage: "eye").labelStyle(SettingsIconStyle(tile: 0x5C8052)) }
                    .accessibilityIdentifier("preview-loading-screen")
                LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"))")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("installed-app-version")
            }.paperListRows()
            Section { SignOutRow() }.paperListRows()
        }.paperForm().paperTitle("Settings")
            .pullToRefresh(.settings)
            .task { await auth.loadProfileIfNeeded() }
            .fullScreenCover(isPresented: $previewingLoadingScreen) {
                LedgerLoadingView()
                    .overlay(alignment: .topTrailing) {
                        Button("Done") { previewingLoadingScreen = false }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .padding(16)
                            .accessibilityIdentifier("dismiss-loading-preview")
                    }
            }
    }
}

/// One row on the main Settings page. VoiceOver reads the name first, then what it is set to.
private struct SettingsRow<Destination: View>: View {
    let title: String
    let icon: String
    let tile: UInt32
    var value: String?
    @ViewBuilder let destination: () -> Destination
    init(_ title: String, icon: String, tile: UInt32, value: String? = nil, @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title; self.icon = icon; self.tile = tile; self.value = value; self.destination = destination
    }
    var body: some View {
        NavigationLink(destination: destination) {
            HStack {
                Label(title, systemImage: icon).labelStyle(SettingsIconStyle(tile: tile))
                Spacer(minLength: 8)
                if let value { Text(value).foregroundStyle(Ink.muted).lineLimit(1) }
            }
        }.accessibilityLabel(title).accessibilityValue(value ?? "")
    }
}

private struct SignOutRow: View {
    @Environment(AccountAuth.self) private var auth
    @Environment(LedgerStore.self) private var store
    @State private var confirming = false
    @State private var syncing = false
    @State private var syncFailed = false
    private var updating: Bool { store.gmail.busy || store.bankUpdating || store.bankMaintenance }
    var body: some View {
        Button(role: .destructive) { syncFailed = false; confirming = true } label: { Text("Sign Out").fontWeight(.semibold).frame(maxWidth: .infinity) }.foregroundStyle(Ink.danger)
            .disabled(auth.busy || syncing || updating).accessibilityIdentifier("sign-out")
            .confirmationDialog(store.hasUnsyncedChanges ? "Some changes aren’t in your cloud copy yet" : "Sign out of \(AppName.text)?", isPresented: $confirming, titleVisibility: .visible) {
                if store.hasUnsyncedChanges {
                    if store.cloudConflict == nil { Button("Sync, Then Sign Out") { Task { await syncThenSignOut() } } }
                    Button("Sign Out Without Syncing", role: .destructive) { auth.signOut() }
                } else { Button("Sign Out", role: .destructive) { auth.signOut() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(explanation) }
        if syncing { ProgressView("Syncing your changes…") }
        else if updating { Text("You can sign out when the current update finishes.").font(.caption).foregroundStyle(Ink.muted) }
        if syncFailed { Text("Your changes couldn’t be synced, so you’re still signed in.").font(.caption).foregroundStyle(Ink.warning).accessibilityIdentifier("sign-out-sync-failed") }
        SignInMessage()
    }
    private var explanation: String {
        if store.hasUnsyncedChanges { return "They’re saved only on this iPhone. They’ll be here when you sign back in on it, but not on another device." }
        return "Your ledger stays on this iPhone, and opens only when you sign back in to this account." + (store.cloudState.enabled ? "" : " It isn’t saved in the cloud.")
    }
    private func syncThenSignOut() async {
        syncing = true; defer { syncing = false }
        await store.synchronizeCloud(waitForInFlight: true)
        if store.hasUnsyncedChanges { syncFailed = true } else { auth.signOut() }
    }
}

private struct NovaSettingsView: View {
    var body: some View {
        PaperForm {
            Section {
                Text("1. In Shortcuts, create a shortcut with \(AppName.text)’s Wake Nova action.")
                Text("2. In iPhone Settings, go to Accessibility → Vocal Shortcuts and add your Wake Nova shortcut.")
                Text("3. Enter ‘Hey Nova’ and repeat it when your iPhone asks.")
                Link("Open Shortcuts", destination: URL(string: "shortcuts://")!)
            } header: { SectionTitle("Wake Nova with your voice") }
              footer: { Text("Your iPhone recognizes the phrase. \(AppName.text) then listens on-device for one request and shows a blue border while the mic is active.") }
            .paperListRows()
            Section {
                Button("Try Nova", systemImage: "mic") {
                    TenderVoiceRequest.shared.open(startsListening: true)
                }.accessibilityIdentifier("try-nova")
            }.paperListRows()
        }.paperForm().navigationTitle("Hey Nova")
    }
}

struct UpdateSettingsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var testSent = false
    var body: some View {
        PaperForm {
            Section {
                Toggle("Shopping & recurring reminders", isOn: Binding(get: { store.ledger.appPreferences?.remindersEnabled ?? true }, set: { value in
                    let saved = store.update { ledger in
                        if ledger.appPreferences == nil { ledger.appPreferences = AppPreferences() }
                        ledger.appPreferences?.remindersEnabled = value
                    }
                    if saved { Task { await store.refreshReminders() } }
                })).accessibilityIdentifier("app-reminders-enabled")
                switch store.notificationPermission {
                case nil: EmptyView()
                case .notDetermined, .denied: NotificationsOffNote()
                default:
                    LabeledContent("Notifications", value: "Allowed")
                    Button("Send a Test Notification") { sendTest() }.accessibilityIdentifier("send-test-notification")
                    if testSent { Text("It arrives in 5 seconds. Lock your iPhone to see it there. If nothing appears, check Focus and iPhone Settings → Notifications.").font(.footnote).foregroundStyle(Ink.muted) }
                }
            } header: { SectionTitle("Reminders") }
              footer: { Text("Shopping reminders arrive 1 hour before the time you confirm. Subscription and trial reminders arrive at 9 AM on the day you choose. Tap one to open what it’s about. Up to \(Ledger.reminderLimit) upcoming reminders are scheduled at a time.") }
            Section {
                if store.hasBankAccounts || store.hasPendingBankImport || store.bankMessage != nil { BankSyncStatusView() }
                else { Text("No bank connected").foregroundStyle(Ink.muted) }
            } header: { SectionTitle("Bank updates") }
              footer: { Text("Updates when you open \(AppName.text), every 5 minutes while it’s open, and when you’re back online. Banks can take time to post changes. Offline, you see your last saved information.") }
        }.paperForm().navigationTitle("Updates & Reminders")
            .pullToRefresh(.accounts)
            // Runs again when people come back from iPhone Settings.
            .task(id: phase) { if phase == .active { await store.checkNotificationPermission() } }
    }
    private func sendTest() {
        Task {
            do { try await AppNotifications.sendTest(); testSent = true }
            catch { store.error = "The test notification couldn’t be sent." }
        }
    }
}
struct ShortcutSettingsView: View {
    @AppStorage(QuickActionsIntent.setupKey) private var setupComplete = false
    @Environment(\.dismiss) private var dismiss
    var onTryShopping: (() -> Void)? = nil

    var body: some View {
        PaperForm {
            Section(caps: "Back Tap") {
                Text("1. In Shortcuts, create a shortcut and add the Open Quick Actions action from \(AppName.text).")
                Text("2. In iPhone Settings, open Accessibility → Touch → Back Tap and choose Double Tap or Triple Tap.")
                Text("3. Select the shortcut you created, then tap the back of your iPhone to try it.")
                Link("Open Shortcuts", destination: URL(string: "shortcuts://")!)
            }.paperListRows()
            Section {
                if setupComplete {
                    Label("Setup complete", systemImage: "checkmark.circle.fill")
                } else {
                    Button("Mark setup complete", systemImage: "checkmark.circle") {
                        setupComplete = true
                        dismiss()
                    }.accessibilityIdentifier("complete-quick-access-setup")
                }
                if let onTryShopping {
                    Button("Try Shopping Mode", systemImage: "basket", action: onTryShopping)
                        .accessibilityIdentifier("open-shopping")
                }
            }.paperListRows()
        }.paperForm().navigationTitle("Quick Actions Shortcut")
    }
}
struct BackupSettingsView: View {
    @Environment(LedgerStore.self) private var store
    @State private var exporter = false
    @State private var importer = false
    @State private var confirm = false
    @State private var pending: Data?
    @State private var document = ExportDocument(data: Data())
    @State private var type = UTType.json
    @State private var filename = "\(AppName.text)-Backup.json"
    @State private var saved: String?
    var body: some View {
        PaperForm {
            Section {
                Button("Save Complete Backup", systemImage: "icloud.and.arrow.up") {
                    do { prepare(try store.completeBackup(), name: "\(AppName.text)-Backup.json", type: .json) }
                    catch { store.error = "Backup could not be created. Check that attachments are present and total no more than 60 MB." }
                }
                Button("Restore Backup", systemImage: "icloud.and.arrow.down") { importer = true }.disabled(store.bankUpdating)
                if let saved { Text(saved).font(.footnote) }
            } footer: { Text("A complete backup includes receipts and photos. Save it to iCloud Drive or anywhere in Files. Backups aren’t automatic. After restoring, reconnect your bank to resume updates.") }
            Section {
                DisclosureGroup("Export for analysis") {
                    Button("Ledger JSON") { do { prepare(try JSONEncoder.tender.encode(store.ledger), name: "\(AppName.text)-Ledger.json", type: .json) } catch { store.error = "Could not create export." } }
                    Button("Expenses CSV") { prepare(Data(store.csv().utf8), name: "\(AppName.text)-Expenses.csv", type: .commaSeparatedText) }
                    Button("Weekly Summary") { prepare(Data(store.summary(days: 7).utf8), name: "\(AppName.text)-Weekly.txt", type: .plainText) }
                    Button("Monthly Summary") { prepare(Data(store.summary().utf8), name: "\(AppName.text)-Monthly.txt", type: .plainText) }
                }
            } footer: { Text("These leave out receipts and photos. They contain your financial information, but never your bank login.") }
        }.paperForm().navigationTitle("Backup & Restore")
            .pullToRefresh(.ledger)
            .fileExporter(isPresented: $exporter, document: document, contentType: type, defaultFilename: filename) { result in
                switch result { case .success: saved = "Backup/export saved to your selected location."; case .failure: store.error = "The file could not be saved. Try another Files location." }
            }
            .fileImporter(isPresented: $importer, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) < LedgerArchive.maximumEncodedBytes else { throw LedgerError.invalidBackup }
                    pending = try Data(contentsOf: url); confirm = true
                } catch { store.error = "Choose a valid \(AppName.text) backup under 120 MB." }
            }
            .confirmationDialog("Replace this ledger with your backup? A local recovery copy will be kept. Bank updates will pause until you reauthorize your connection.", isPresented: $confirm, titleVisibility: .visible) {
                Button("Restore", role: .destructive) { if let pending { store.restore(pending) }; pending = nil }
                Button("Cancel", role: .cancel) { pending = nil }
            }
    }
    private func prepare(_ data: Data, name: String, type: UTType) { document = ExportDocument(data: data); filename = name; self.type = type; exporter = true }
}
struct PrivacySettingsView: View {
    private enum Removal {
        case bank, everything, reset
        var title: String {
            switch self {
            case .bank: "Wipe My Bank Information"
            case .everything: "Delete All My \(AppName.text) Data"
            case .reset: "Reset App"
            }
        }
        var question: String {
            switch self {
            case .bank: "Wipe bank data and revoke access?"
            case .everything: "Delete all \(AppName.text) data and revoke bank access?"
            case .reset: "Reset \(AppName.text)?"
            }
        }
        var consequences: String {
            switch self {
            case .bank: "Removes linked accounts, their expense records, imported activity and local recovery copies. Backups you exported stay in Files."
            case .everything: "Removes bank information, manual records, photos, email suggestions and Gmail access on this device. To remove Gmail access entirely, also revoke it in your Google Account. Backups you exported stay in Files."
            case .reset: "Deletes everything in \(AppName.text) on this iPhone, including receipts, preferences and notifications, revokes bank access and signs you out. Your online account stays, so you can sign in again and start fresh. Backups you exported stay in Files."
            }
        }
    }
    @Environment(LedgerStore.self) private var store
    @State private var removal = Removal.bank
    @State private var confirm = false
    @State private var exporter = false
    @State private var busy = false
    @State private var document = ExportDocument(data: Data())
    @State private var message: String?
    private var blocked: Bool { busy || store.bankUpdating || store.gmail.busy }
    private var remoteAccessUnknown: Bool { !store.isAccountLedger && BankConfiguration.load() == nil && (removal == .reset || store.ledger.accounts.contains { $0.bankAccountKey != nil }) }
    var body: some View {
        PaperForm {
            Section {
                protection("On this iPhone", icon: "lock", tile: 0x3A5145, "Bank credentials stay in the encrypted backend vault. Device access uses Keychain, and ledger and receipt files use iOS file protection. Photo recognition and \(AppName.text)’s dictation run on device. Your exported backups follow your own storage settings.")
                protection("What connected AI can see", icon: "sparkles", tile: 0x4E7566, "AI Connections is optional. Approved assistants can use your shared app information, including bank names and balances. Bank account/card numbers and connection credentials are excluded from AI tools. Receipt and profile-photo files stay on this device.")
                protection("Weather and location", icon: "cloud.sun", tile: 0x35705F, "Weather on Home is optional. If you allow location, your approximate location is sent only to the National Weather Service while the app is open, and isn’t saved on this device.")
            } header: { SectionTitle("How your data is protected") }
            Section {
                removalRow(.bank, "Disconnects your banks and removes their accounts and activity.").accessibilityIdentifier("wipe-bank-information")
                removalRow(.everything, "Also removes purchases you added, photos and email suggestions.").accessibilityIdentifier("delete-all-data")
                removalRow(.reset, "Deletes your data, removes your saved login and goes back to sign in.").accessibilityIdentifier("reset-app")
                if remoteAccessUnknown { Text("No connection credentials are saved. Deletion can remove device data, but cannot verify or revoke old remote bank access.").font(.footnote).foregroundStyle(Ink.warning) }
                if busy { ProgressView("Revoking bank access and deleting data…") }
                else if blocked { Text("You can delete data when the current update finishes.").font(.footnote).foregroundStyle(Ink.muted) }
                if let message { Text(message).font(.footnote) }
            } header: { SectionTitle("Delete or reset") }
              footer: { Text("You can save a backup first. You’ll always be asked before anything is deleted.") }
        }.paperForm().navigationTitle("Privacy & Delete Data")
            .pullToRefresh(.settings)
            .confirmationDialog(remoteAccessUnknown ? "Delete device data? Old remote bank access cannot be revoked without connection settings." : removal.question, isPresented: $confirm, titleVisibility: .visible) {
                Button("Save Backup, Then Delete", role: .destructive) {
                    do { document = ExportDocument(data: try store.completeBackup()); exporter = true }
                    catch { store.error = "Backup could not be prepared. No data has been deleted." }
                }
                Button("Delete Without a Backup", role: .destructive) { Task { await erase() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(removal.consequences) }
            .fileExporter(isPresented: $exporter, document: document, contentType: .json, defaultFilename: "\(AppName.text)-Before-Deletion.json") { result in
                if case .success = result { Task { await erase() } }
                else { message = "Backup was not saved. No deletion was performed." }
            }
    }
    private func protection(_ title: String, icon: String, tile: UInt32, _ detail: String) -> some View {
        DisclosureGroup { Text(detail).font(.footnote).foregroundStyle(Ink.muted) } label: {
            Label(title, systemImage: icon).labelStyle(SettingsIconStyle(tile: tile))
        }
    }
    private func removalRow(_ choice: Removal, _ detail: String) -> some View {
        Button(role: .destructive) { removal = choice; confirm = true } label: {
            VStack(alignment: .leading, spacing: Gap.line) {
                Text(choice.title).foregroundStyle(Ink.danger)
                Text(detail).font(.footnote).foregroundStyle(Ink.muted)
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).multilineTextAlignment(.leading)
        }.disabled(blocked)
    }
    private func erase() async {
        guard !busy, !store.bankUpdating, !store.gmail.busy else { return }
        // The choice can't change once deletion starts, even though this screen stays open.
        let bankOnly = removal == .bank, resetApp = removal == .reset
        busy = true; store.bankMaintenance = true; defer { busy = false; store.bankMaintenance = false }
        do {
            let unknown = remoteAccessUnknown
            if store.isAccountLedger {
                if bankOnly { try await store.wipeCloudBankRecords() }
                else { try await store.eraseCloudLedger() }
                guard let client = store.bankClient else { throw BankError.message("Sign in again before removing bank access.") }
                try await client.disconnect()
            }
            if resetApp || !store.isAccountLedger { if let config = BankConfiguration.load() { try await BankClient(configuration: config).disconnect() } }
            try store.eraseLocalData(bankOnly: bankOnly)
            if resetApp {
                try await AppReset.forgetLoginAndPreferences()
                NotificationCenter.default.post(name: .resetToLogin, object: nil)
            }
            message = unknown ? "Device data removed. Old remote bank access could not be verified or revoked; manage it with the bank/provider." : bankOnly ? "Bank information removed and saved connections revoked." : "\(AppName.text) data deleted. Restore a saved backup if you return, then reconnect your bank."
        } catch { message = "Deletion could not finish: " + error.localizedDescription + " Retry before assuming all data was removed." }
    }
}

struct ArchiveSettingsView: View {
    @Environment(LedgerStore.self) private var store
    var body: some View {
        let fixedMonths = (store.ledger.monthlyFixedExpenses ?? [:]).filter { $0.value.contains { $0.archivedAt != nil } }
        let archived = store.ledger.archivedItems
        let fixedNow = (store.ledger.fixedExpenses ?? []).filter { $0.archivedAt != nil }
        let cards = store.ledger.accounts.filter { $0.isArchived == true }
        List {
            if store.ledger.archivedItemCount == 0 {
                Section { Text("Nothing in your archive").foregroundStyle(Ink.muted).accessibilityIdentifier("archive-empty") }.paperListRows()
            }
            Section { Text("Restore items you removed from \(AppName.text). Restoring a manual expense reapplies its balance deduction only while its original balance snapshot is still current.").font(.footnote) }
            if !(archived?.envelopes ?? []).isEmpty {
                Section(caps: "Envelopes") {
                    ForEach(archived?.envelopes ?? []) { item in
                        restoreRow(item.category.name) { _ = store.update { $0.restoreCategory(item.id) } }
                    }
                }.paperListRows()
            }
            if !(archived?.expenses ?? []).isEmpty {
                Section(caps: "Expenses") {
                    ForEach(archived?.expenses ?? []) { item in
                        restoreRow(item.expense.merchant + " · " + Money.format(item.expense.amount)) { _ = store.update { try $0.restoreExpense(item.id) } }
                    }
                }.paperListRows()
            }
            if !fixedNow.isEmpty || !fixedMonths.isEmpty {
                Section(caps: "Fixed expenses") {
                    ForEach(fixedNow) { fixed in
                        restoreRow(fixed.name) { _ = store.update { ledger in if let index = ledger.fixedExpenses?.firstIndex(where: { $0.id == fixed.id }) { ledger.fixedExpenses?[index].archivedAt = nil } } }
                    }
                    ForEach(fixedMonths.keys.sorted(), id: \.self) { month in
                        ForEach((fixedMonths[month] ?? []).filter { $0.archivedAt != nil }) { fixed in
                            restoreRow(fixed.name + " · " + month) {
                                _ = store.update { ledger in
                                    if let index = ledger.monthlyFixedExpenses?[month]?.firstIndex(where: { $0.id == fixed.id }) {
                                        ledger.monthlyFixedExpenses?[month]?[index].archivedAt = nil
                                    }
                                }
                            }
                        }
                    }
                }.paperListRows()
            }
            if !(archived?.recurring ?? []).isEmpty {
                Section(caps: "Subscriptions & recurring payments") {
                    ForEach(archived?.recurring ?? []) { item in
                        restoreRow(item.name) { if store.update({ $0.restoreRecurring(item.id) }) { Task { await store.refreshReminders() } } }
                    }
                }.paperListRows()
            }
            if !(archived?.groceries ?? []).isEmpty {
                Section(caps: "Groceries") {
                    ForEach(archived?.groceries ?? []) { item in
                        restoreRow(item.name) { if store.update({ $0.restoreGrocery(item.id) }) { Task { await store.refreshReminders() } } }
                    }
                }.paperListRows()
            }
            if !cards.isEmpty {
                Section(caps: "Accounts & cards") {
                    ForEach(cards) { item in
                        HStack {
                            NavigationLink { ArchivedCardDetailView(accountID: item.id) } label: { Text(item.name) }
                            Button("Restore") { _ = store.update { try $0.restoreCardAndHistory(item.id) } }
                                .buttonStyle(.bordered).frame(minHeight: 44).accessibilityIdentifier("restore-card-" + item.id.uuidString)
                        }
                    }
                }.paperListRows()
            }
        }.paperForm().navigationTitle("Archive")
            .pullToRefresh(.ledger)
    }
    private func restoreRow(_ name: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(name); Spacer()
            Button("Restore", action: action).buttonStyle(.bordered).frame(minHeight: 44)
        }
    }
}

struct ArchivedCardDetailView: View {
    @Environment(LedgerStore.self) private var store
    let accountID: UUID
    @State private var preview: URL?
    private var account: Account? { store.ledger.accounts.first { $0.id == accountID } }
    private var history: ArchivedCardHistory? { store.ledger.archivedCards?.first { $0.id == accountID } }
    var body: some View {
        List {
            Section {
                Text("This card’s saved information is kept here until you restore it.").font(.footnote)
                Text("Saved balance: " + Money.format(account?.available ?? 0))
            }
            Section(caps: "Bank transactions") {
                ForEach((history?.bankItems ?? []).flatMap(\.transactions).sorted { $0.date > $1.date }) { transaction in
                    VStack(alignment: .leading, spacing: 8) {
                        BankActivityRow(transaction: transaction)
                        if let details = history?.details[transaction.id] {
                            if !details.note.isEmpty { Text(details.note).font(.subheadline) }
                            ForEach(details.attachments, id: \.self) { file in
                                Button("View receipt") { preview = store.attachmentURL(file) }
                            }
                        }
                    }
                }
            }
            Section(caps: "Manual & categorized expenses") {
                ForEach(history?.expenses ?? []) { expense in
                    VStack(alignment: .leading, spacing: 8) {
                        ExpenseListRow(expense: expense)
                        if !expense.note.isEmpty { Text(expense.note).font(.subheadline) }
                        if let file = expense.attachment { Button("View receipt") { preview = store.attachmentURL(file) } }
                    }
                }
            }
            Section(caps: "Related groceries") { ForEach(history?.groceries ?? []) { Text($0.name) } }
            Section(caps: "Related recurring payments") { ForEach(history?.recurring ?? []) { Text($0.name) } }
        }.paperForm().navigationTitle(account?.name ?? "Archived card")
            .pullToRefresh(.ledger)
            .quickLookPreview($preview)
    }
}
