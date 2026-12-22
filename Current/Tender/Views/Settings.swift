import SwiftUI
import UniformTypeIdentifiers
import QuickLook
enum SettingsRoute: Hashable { case profile, aiConnections, accounts, updates, archive, backup, privacy }

struct SettingsView: View {
    @Environment(AccountAuth.self) private var auth
    @State private var resetting = false
    @State private var previewingLoadingScreen = false
    @Environment(LedgerStore.self) private var store
    var body: some View {
        PaperForm {
            Section {
                NavigationLink { ProfileSettingsView() } label: { ProfileIdentityHeader() }
                    .accessibilityIdentifier("profile-settings-header")
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 16))
            }.paperListRows()
            Section(caps: "Signed in") {
                Text(auth.email)
                if auth.sessionExpired { SignInExpiredNotice() }
                SignOutRow()
                #if DEBUG && targetEnvironment(simulator)
                if TestAccounts.isOn { TestAccountsWaiting() }
                #endif
            }.paperListRows()
            Section(caps: "Your money") {
                NavigationLink { AccountForm() } label: { Label("Accounts & Cash Wallet", systemImage: "wallet.bifold").labelStyle(SettingsIconStyle(tile: 0x3F7A4E)) }
                NavigationLink { EmailSubscriptionsView() } label: { Label("Subscription Emails", systemImage: "envelope").labelStyle(SettingsIconStyle(tile: 0x35705F)) }
                NavigationLink { AIConnectionsView() } label: { Label("AI Connections", systemImage: "sparkles").labelStyle(SettingsIconStyle(tile: 0x4E7566)) }.accessibilityIdentifier("ai-connections-settings")
            }.paperListRows()
            Section(caps: "Preferences") {
                NavigationLink { ProfileSettingsView() } label: { Label("Profile", systemImage: "person.crop.square").labelStyle(SettingsIconStyle(tile: 0x5A6E62)) }
                    .accessibilityIdentifier("profile-settings")
                NavigationLink { UpdateSettingsView() } label: { Label("Bank Updates & Reminders", systemImage: "arrow.triangle.2.circlepath").labelStyle(SettingsIconStyle(tile: 0x6B7336)) }
                NavigationLink { ShortcutSettingsView() } label: { Label("Quick Actions Shortcut", systemImage: "hand.tap").labelStyle(SettingsIconStyle(tile: 0x2C6A64)) }
                NavigationLink { NovaSettingsView() } label: { Label("Hey Nova", systemImage: "waveform.circle").labelStyle(SettingsIconStyle(tile: 0x44695A)) }
                    .accessibilityIdentifier("nova-settings")
                Button { previewingLoadingScreen = true } label: { Label("Preview Loading Screen", systemImage: "eye").labelStyle(SettingsIconStyle(tile: 0x5C8052)) }
                    .accessibilityIdentifier("preview-loading-screen")
            }.paperListRows()
            Section(caps: "Your data") {
                NavigationLink { ArchiveSettingsView() } label: { Label("Archive", systemImage: "archivebox").labelStyle(SettingsIconStyle(tile: 0x5A6E62)) }
                NavigationLink { BackupSettingsView() } label: { Label("iCloud & Backup", systemImage: "icloud").labelStyle(SettingsIconStyle(tile: 0x35705F)) }
                NavigationLink { PrivacySettingsView() } label: { Label("Privacy & Delete Data", systemImage: "lock.shield").labelStyle(SettingsIconStyle(tile: 0x3A5145)) }
                Button(role: .destructive) { resetting = true } label: { Label("Reset App", systemImage: "arrow.counterclockwise").labelStyle(SettingsIconStyle(tile: 0xA0524A)) }
                if store.ledger.isDemo { NavigationLink("Review Old Sample Data") { SampleCleanupView() } }
            }.paperListRows()
            Section {
                LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"))")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("installed-app-version")
            }.paperListRows()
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
            .sheet(isPresented: $resetting) { NavigationStack { PrivacySettingsView(resetApp: true).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { resetting = false } } } } }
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
        Button("Sign Out", role: .destructive) { syncFailed = false; confirming = true }.foregroundStyle(Ink.danger)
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
        return "Your ledger stays on this iPhone, and opens only when you sign back in to this account." + (store.icloud.isUpToDate(store) ? " It’s also saved in your iCloud." : store.cloudState.enabled ? "" : " It isn’t saved anywhere else yet.")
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
    var body: some View {
        PaperForm {
            Section {
                Text("Bank balances and activity update automatically when you open \(AppName.text), every five minutes while it is active, and after the internet reconnects. Banks can take time to post changes.")
                BankSyncStatusView()
                Text("Without internet, \(AppName.text) keeps your last saved information and shows when it was updated.").font(.footnote)
            } header: { SectionTitle("Bank freshness") }
            Section {
                Toggle("Shopping & recurring reminders", isOn: Binding(get: { store.ledger.appPreferences?.remindersEnabled ?? true }, set: { value in
                    let saved = store.update { ledger in
                        if ledger.appPreferences == nil { ledger.appPreferences = AppPreferences() }
                        ledger.appPreferences?.remindersEnabled = value
                    }
                    if saved { Task { await store.refreshReminders() } }
                })).accessibilityIdentifier("app-reminders-enabled")
                Text("Shopping reminders arrive one hour before the time you confirm. Subscription and trial reminders arrive at 9 AM on the day you choose. \(AppName.text) schedules the nearest 60 future reminders.")
                Button("Enable Notifications") { Task { _ = await store.enableReminders(); await store.refreshReminders() } }
            } header: { SectionTitle("Reminders") }
        }.paperForm().navigationTitle("Updates & Reminders")
            .pullToRefresh(.accounts)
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
    @State private var hasEarlierCopies = false
    var body: some View {
        PaperForm {
            ICloudSettingsSections()
            Section {
                Button("Save Complete Backup", systemImage: "square.and.arrow.up") {
                    do { prepare(try store.completeBackup(), name: "\(AppName.text)-Backup.json", type: .json) }
                    catch { store.error = "Backup could not be created. Check that attachments are present and total no more than 60 MB." }
                }
                Button("Restore Backup", systemImage: "square.and.arrow.down") { importer = true }.disabled(store.bankUpdating)
                if let saved { Text(saved).font(.footnote) }
                if hasEarlierCopies { NavigationLink("Earlier Copies") { EarlierCopiesView() }.accessibilityIdentifier("earlier-copies") }
            } header: { SectionTitle("Backup file") } footer: { Text("A file you save yourself, with your receipts and photos included. After you restore one, your bank needs to be connected again.") }
            .paperListRows()
            Section {
                DisclosureGroup("Export for analysis") {
                    Button("Ledger JSON") { do { prepare(try JSONEncoder.tender.encode(store.ledger), name: "\(AppName.text)-Ledger.json", type: .json) } catch { store.error = "Could not create export." } }
                    Button("Expenses CSV") { prepare(Data(store.csv().utf8), name: "\(AppName.text)-Expenses.csv", type: .commaSeparatedText) }
                    Button("Weekly Summary") { prepare(Data(store.summary(days: 7).utf8), name: "\(AppName.text)-Weekly.txt", type: .plainText) }
                    Button("Monthly Summary") { prepare(Data(store.summary().utf8), name: "\(AppName.text)-Monthly.txt", type: .plainText) }
                }
            } footer: { Text("Analysis exports omit attachment files. Exports contain financial information; bank access tokens are never included.") }
        }.paperForm().navigationTitle("iCloud & Backup")
            .onAppear { hasEarlierCopies = !EarlierCopiesView.find(in: store.root).isEmpty }
            .onChange(of: store.icloud.question) { hasEarlierCopies = !EarlierCopiesView.find(in: store.root).isEmpty }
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
    var resetApp = false
    @Environment(LedgerStore.self) private var store
    @State private var bankOnly = true
    @State private var confirm = false
    @State private var exporter = false
    @State private var busy = false
    @State private var document = ExportDocument(data: Data())
    @State private var message: String?
    private var remoteAccessUnknown: Bool { !store.isAccountLedger && BankConfiguration.load() == nil && (resetApp || store.ledger.accounts.contains { $0.bankAccountKey != nil }) }
    var body: some View {
        PaperForm {
            Section(caps: "Protection") {
                Text("Bank credentials stay in the encrypted backend vault. Device access uses Keychain, and ledger and receipt files use iOS file protection. Photo recognition and \(AppName.text)’s dictation run on device.")
                Text("AI Connections is optional. Approved assistants can use your shared app information, including bank names and balances. Bank account/card numbers and connection credentials are excluded from AI tools. Receipt and profile-photo files are never shared with them. Your exported backups follow your own storage settings.").font(.footnote)
                if store.icloud.isAvailable { Text("If Save to iCloud is on, your ledger, receipts and photos are also kept in your own private iCloud. Bank logins and passwords aren’t.").font(.footnote) }
                Text("Weather on Home is optional. If you allow location, your approximate location is sent only to the National Weather Service while the app is open, and isn’t saved on this device.").font(.footnote)
            }
            Section {
                if !resetApp { Button("Wipe My Bank Information", role: .destructive) { bankOnly = true; confirm = true }.disabled(busy || store.bankUpdating || store.gmail.busy) }
                Button(resetApp ? "Reset App" : "Delete All My \(AppName.text) Data", role: .destructive) { bankOnly = false; confirm = true }.disabled(busy || store.bankUpdating || store.gmail.busy).accessibilityIdentifier("delete-all-data")
                if resetApp { Text("Forgets your saved \(AppName.text) login, clears all local \(AppName.text) accounts, ledgers, receipts, credentials, preferences and notifications, revokes saved bank connections, and returns to the login page. You will need to sign in again. If you keep your iCloud copy, it comes back when you sign in again. Exported backups remain in Files. Your online Firebase account remains; you can sign in again to start a fresh local ledger.").font(.footnote) }
                if remoteAccessUnknown { Text("No connection credentials are saved. Deletion can remove device data, but cannot verify or revoke old remote bank access.").font(.footnote).foregroundStyle(Ink.warning) }
                if busy { ProgressView("Revoking bank access and deleting data…") }
                if let message { Text(message).font(.footnote) }
            } footer: { Text("Bank wipe revokes saved bank connections and removes linked accounts, their expense records, imported activity and local recovery copies. Delete All also removes manual records, photos, email suggestions and Gmail credentials on this device. Revoke Google access in your Google Account to remove the grant entirely. Reset signs you out; it does not delete your Firebase account. Independently exported backups remain yours to delete in Files.") }
        }.paperForm().navigationTitle(resetApp ? "Reset App" : "Privacy & Delete Data")
            .pullToRefresh(.settings)
            .onAppear { if resetApp { bankOnly = false } }
            .confirmationDialog(remoteAccessUnknown ? "Delete device data? Old remote bank access cannot be revoked without connection settings." : bankOnly ? "Wipe bank data and revoke access?" : "Delete all \(AppName.text) data and revoke bank access?", isPresented: $confirm, titleVisibility: .visible) {
                if hasICloudCopy && !bankOnly {
                    Button("Delete, but Keep My iCloud Copy", role: .destructive) { Task { await erase(.keepICloud) } }
                    Button("Delete Everywhere, Including iCloud", role: .destructive) { Task { await erase(.everywhere) } }
                }
                Button(hasICloudCopy && !bankOnly ? "Save a File, Then Delete Everywhere" : "Save Backup, Then Delete", role: .destructive) {
                    do { document = ExportDocument(data: try store.completeBackup()); exporter = true }
                    catch { store.error = "Backup could not be prepared. No data has been deleted." }
                }
                if !hasICloudCopy || bankOnly { Button("Delete Without a Backup", role: .destructive) { Task { await erase() } } }
                Button("Cancel", role: .cancel) {}
            }
            .fileExporter(isPresented: $exporter, document: document, contentType: .json, defaultFilename: "\(AppName.text)-Before-Deletion.json") { result in
                if case .success = result { Task { await erase() } }
                else { message = "Backup was not saved. No deletion was performed." }
            }
    }
    private var hasICloudCopy: Bool { store.icloud.hasSavedCopy }
    private enum ICloudCopyChoice { case everywhere, keepICloud }
    private func erase(_ choice: ICloudCopyChoice = .everywhere) async {
        guard !busy, !store.bankUpdating, !store.gmail.busy else { return }
        let keeping = choice == .keepICloud
        if keeping {
            busy = true; await store.icloud.sync(store, now: true); busy = false
            guard store.icloud.isUpToDate(store) else { message = "Your iCloud copy isn’t up to date yet, so nothing was deleted. Open iCloud & Backup to see why."; return }
        }
        busy = true; store.bankMaintenance = true; defer { busy = false; store.bankMaintenance = false }
        do {
            let unknown = remoteAccessUnknown
            await store.icloud.finishCurrentWork()
            // iCloud first. If it can't be reached, nothing has been deleted yet.
            if !bankOnly, !keeping, hasICloudCopy { try await store.icloud.eraseCopy(store) }
            if store.isAccountLedger {
                if bankOnly { try await store.wipeCloudBankRecords() }
                else { try await store.eraseCloudLedger() }
                guard let client = store.bankClient else { throw BankError.message("Sign in again before removing bank access.") }
                try await client.disconnect()
            }
            if resetApp || !store.isAccountLedger { if let config = BankConfiguration.load() { try await BankClient(configuration: config).disconnect() } }
            try store.eraseLocalData(bankOnly: bankOnly)
            var note = ""
            if store.icloud.isAvailable {
                if !bankOnly { try store.icloud.phoneWasCleared(keepingCopy: keeping, store) }
                else if hasICloudCopy {
                    store.bankMaintenance = false
                    try await store.icloud.bankWasWiped(store)
                    if !store.icloud.isUpToDate(store) { note = store.icloud.isOn ? " Your iCloud copy still has it, and will be updated when iCloud can be reached." : " Your iCloud copy still has it. You can delete that copy in iCloud & Backup." }
                }
            }
            if resetApp {
                try await AppReset.forgetLoginAndPreferences()
                NotificationCenter.default.post(name: .resetToLogin, object: nil)
            }
            message = unknown ? "Device data removed. Old remote bank access could not be verified or revoked; manage it with the bank/provider." : bankOnly ? "Bank information removed and saved connections revoked." + note : keeping ? "Your data was deleted from this iPhone and kept in iCloud. To get it back, open iCloud & Backup, then reconnect your bank." : "\(AppName.text) data deleted. Restore a saved backup if you return, then reconnect your bank."
        } catch { message = "Deletion could not finish: " + error.localizedDescription + " Retry before assuming all data was removed." }
    }
}

struct ArchiveSettingsView: View {
    @Environment(LedgerStore.self) private var store
    var body: some View {
        let fixedMonths = (store.ledger.monthlyFixedExpenses ?? [:]).filter { $0.value.contains { $0.archivedAt != nil } }
        List {
            Section { Text("Restore items you removed from \(AppName.text). Restoring a manual expense reapplies its balance deduction only while its original balance snapshot is still current.").font(.footnote) }
            Section(caps: "Envelopes") {
                ForEach(store.ledger.archivedItems?.envelopes ?? []) { item in
                    restoreRow(item.category.name) { _ = store.update { $0.restoreCategory(item.id) } }
                }
                if (store.ledger.archivedItems?.envelopes ?? []).isEmpty { Text("No archived envelopes").foregroundStyle(Ink.muted) }
            }
            Section(caps: "Expenses") {
                ForEach(store.ledger.archivedItems?.expenses ?? []) { item in
                    restoreRow(item.expense.merchant + " · " + Money.format(item.expense.amount)) { _ = store.update { try $0.restoreExpense(item.id) } }
                }
                if (store.ledger.archivedItems?.expenses ?? []).isEmpty { Text("No archived expenses").foregroundStyle(Ink.muted) }
            }
            Section(caps: "Fixed expenses") {
                ForEach((store.ledger.fixedExpenses ?? []).filter { $0.archivedAt != nil }) { fixed in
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
                if fixedMonths.isEmpty && !(store.ledger.fixedExpenses ?? []).contains(where: { $0.archivedAt != nil }) { Text("No archived fixed expenses").foregroundStyle(Ink.muted) }
            }
            Section(caps: "Subscriptions & recurring payments") {
                ForEach(store.ledger.archivedItems?.recurring ?? []) { item in
                    restoreRow(item.name) { if store.update({ $0.restoreRecurring(item.id) }) { Task { await store.refreshReminders() } } }
                }
                if (store.ledger.archivedItems?.recurring ?? []).isEmpty { Text("No archived payments").foregroundStyle(Ink.muted) }
            }
            Section(caps: "Groceries") {
                ForEach(store.ledger.archivedItems?.groceries ?? []) { item in
                    restoreRow(item.name) { if store.update({ $0.restoreGrocery(item.id) }) { Task { await store.refreshReminders() } } }
                }
                if (store.ledger.archivedItems?.groceries ?? []).isEmpty { Text("No archived groceries").foregroundStyle(Ink.muted) }
            }
            Section(caps: "Accounts & cards") {
                ForEach(store.ledger.accounts.filter { $0.isArchived == true }) { item in
                    HStack {
                        NavigationLink { ArchivedCardDetailView(accountID: item.id) } label: { Text(item.name) }
                        Button("Restore") { _ = store.update { try $0.restoreCardAndHistory(item.id) } }
                            .buttonStyle(.bordered).frame(minHeight: 44).accessibilityIdentifier("restore-card-" + item.id.uuidString)
                    }
                }
                if !store.ledger.accounts.contains(where: { $0.isArchived == true }) { Text("No archived accounts").foregroundStyle(Ink.muted) }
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
