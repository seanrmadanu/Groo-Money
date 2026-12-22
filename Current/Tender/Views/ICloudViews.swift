import SwiftUI

/// The iCloud part of Settings → iCloud & Backup.
struct ICloudSettingsSections: View {
    @Environment(LedgerStore.self) private var store
    @State private var erasing = false
    @State private var working = false
    @State private var message: String?
    private var icloud: ICloudSync { store.icloud }
    var body: some View {
        if icloud.isAvailable {
            Section {
                Toggle("Save to iCloud", isOn: Binding(get: { icloud.isOn }, set: { on in Task { if on { await icloud.turnOn(store) } else { await icloud.turnOff(store) } } }))
                    .tint(Ink.green).disabled(working || icloud.choice == .kept).accessibilityIdentifier("icloud-toggle")
                if icloud.choice == .kept {
                    Text("Your data was cleared from this iPhone and kept in iCloud.").font(.subheadline)
                    Button("Bring Back My Data", systemImage: "icloud.and.arrow.down") { run { await icloud.turnOn(store) } }.accessibilityIdentifier("icloud-bring-back")
                } else if icloud.question == nil {
                    ICloudStatusRow()
                    if icloud.isOn { Button("Save Now", systemImage: "icloud.and.arrow.up") { run { await icloud.sync(store, now: true) } }.disabled(icloud.status == .working || working).accessibilityIdentifier("icloud-save-now") }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(Ink.warning) }
            } header: { SectionTitle("iCloud") } footer: {
                Text("\(AppName.text) saves your ledger, receipts and photos to your own private iCloud. On a new iPhone, sign in to the same iCloud and the same \(AppName.text) account to get them back. Bank logins and passwords are never saved there.")
            }
            .paperListRows()
            if let question = icloud.question { ICloudQuestionSection(question: question) }
            if !icloud.isOn, icloud.hasSavedCopy || icloud.choice == .kept {
                Section {
                    Button("Delete My iCloud Copy", role: .destructive) { erasing = true }.foregroundStyle(Ink.danger).disabled(working).accessibilityIdentifier("icloud-delete-copy")
                }.paperListRows()
                .confirmationDialog("Delete your iCloud copy?", isPresented: $erasing, titleVisibility: .visible) {
                    Button("Delete From iCloud", role: .destructive) { run {
                        do { try await icloud.eraseCopy(store); if icloud.choice == .kept { try icloud.phoneWasCleared(keepingCopy: false, store) } }
                        catch { message = "Your iCloud copy wasn’t deleted. " + error.localizedDescription }
                    } }
                    Button("Cancel", role: .cancel) {}
                } message: { Text(icloud.choice == .kept ? "It’s the only copy of your data. This can’t be undone." : "What’s on this iPhone stays. The iCloud copy can’t be brought back.") }
            }
        }
    }
    private func run(_ work: @escaping () async -> Void) {
        guard !working else { return }
        working = true; message = nil
        Task { await work(); working = false }
    }
}

struct ICloudStatusRow: View {
    @Environment(LedgerStore.self) private var store
    var body: some View {
        let icloud = store.icloud
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if icloud.isOn, icloud.status == .working { ProgressView().controlSize(.small) }
            else { Image(systemName: look.symbol).foregroundStyle(look.color).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 3) {
                Text(look.title)
                if let detail = look.detail { Text(detail).font(.footnote).foregroundStyle(Ink.muted) }
            }
        }.accessibilityElement(children: .combine).accessibilityIdentifier("icloud-status")
    }
    private var look: (title: String, detail: String?, symbol: String, color: Color) {
        let icloud = store.icloud
        let last = icloud.lastSaved.map { "Last saved " + $0.formatted(date: .abbreviated, time: .shortened) + "." }
        let safe = "Your changes are safe on this iPhone."
        guard icloud.isOn else { return ("Only on this iPhone", icloud.hasSavedCopy ? "New changes aren’t saved to iCloud. The copy already there is kept." : "Turn this on so you don’t lose your data with your phone.", "iphone", Ink.muted) }
        switch icloud.status {
        case .saved where icloud.isUpToDate(store): return ("Saved to iCloud", last, "checkmark.icloud", Ink.green)
        case .idle, .saved: return ("Saves automatically", last, "icloud", Ink.green)
        case .working: return (icloud.filesLeft > 0 ? "Moving photos, \(icloud.filesLeft) left" : "Checking iCloud…", last, "icloud", Ink.green)
        case .waitingForInternet: return ("Waiting for internet", safe + " They’ll be saved to iCloud when you’re back online.", "wifi.slash", Ink.muted)
        case .signedOut: return ("Sign in to iCloud", safe + " To save them to iCloud too, open iPhone Settings and sign in at the top.", "person.icloud", Ink.warning)
        case .restricted: return ("iCloud isn’t allowed", safe + " In iPhone Settings, tap your name, then iCloud, and check that \(AppName.text) is on.", "lock.icloud", Ink.warning)
        case .full: return ("Your iCloud is full", safe + " Free up iCloud space in iPhone Settings, then tap Save Now.", "exclamationmark.icloud", Ink.warning)
        case .busy: return ("iCloud is busy", safe + " \(AppName.text) will try again by itself.", "icloud", Ink.muted)
        case .needsAppUpdate: return ("Update \(AppName.text)", "Another phone saved with a newer version. Update the app here to keep saving.", "arrow.down.app", Ink.warning)
        case .failed(let reason): return ("Couldn’t save to iCloud", reason + " " + safe, "exclamationmark.icloud", Ink.warning)
        }
    }
}

/// Shown only when saving would mean guessing whose data to keep.
struct ICloudQuestionSection: View {
    @Environment(LedgerStore.self) private var store
    let question: ICloudQuestion
    @State private var chosen: CloudMergePreference?
    private var usesTwoCopies: Bool { [.bothHaveData, .startedOver, .conflict].contains(question.kind) }
    var body: some View {
        Section {
            Text(title).font(.headline)
            Text(explanation).font(.subheadline)
            if usesTwoCopies, question.kind != .conflict {
                LabeledContent("On this iPhone", value: purchases(store.ledger.expenses.count))
                LabeledContent("In iCloud", value: purchases(question.purchases ?? 0) + (question.savedAt.map { ", " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
            }
            switch question.kind {
            case .bothHaveData, .startedOver, .conflict:
                Button("Use What’s on This iPhone") { chosen = .phone }.accessibilityIdentifier("icloud-use-phone")
                Button("Use What’s in iCloud") { chosen = .cloud }.accessibilityIdentifier("icloud-use-icloud")
            case .copyDeleted, .otherICloudAccount, .someoneElsesICloud:
                Button("Save This iPhone’s Data to iCloud") { Task { await store.icloud.resolve(.phone, store) } }.accessibilityIdentifier("icloud-start-copy")
                Button("Keep It Only on This iPhone") { Task { await store.icloud.turnOff(store) } }.accessibilityIdentifier("icloud-phone-only")
            case .phoneCopyDamaged:
                Button("Bring Back My iCloud Copy") { chosen = .cloud }.accessibilityIdentifier("icloud-use-icloud")
            }
        } header: { SectionTitle("Needs your answer") }
        .paperListRows()
        .confirmationDialog(chosen == .phone ? "Use what’s on this iPhone?" : "Use what’s in iCloud?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }), titleVisibility: .visible) {
            Button(chosen == .phone ? "Use This iPhone" : "Use iCloud") { if let side = chosen { chosen = nil; Task { await store.icloud.resolve(side, store) } } }
            Button("Cancel", role: .cancel) { chosen = nil }
        } message: { Text(question.kind == .phoneCopyDamaged ? "The file that couldn’t be opened is kept on this iPhone." : question.kind == .conflict ? "This only settles the details that don’t match. Both versions are kept under Earlier Copies." : "The version you don’t pick is kept under Earlier Copies on this iPhone.") }
    }
    private func purchases(_ count: Int) -> String { count == 1 ? "1 purchase" : "\(count) purchases" }
    private var title: String {
        switch question.kind {
        case .bothHaveData: "Which data do you want to use?"
        case .startedOver: "Your iCloud copy was started over"
        case .conflict: "Two phones changed the same thing"
        case .copyDeleted: "Your iCloud copy was deleted"
        case .otherICloudAccount: "This iPhone uses a different iCloud"
        case .someoneElsesICloud: "Is this your iCloud?"
        case .phoneCopyDamaged: "Your data on this iPhone can’t be opened"
        }
    }
    private var explanation: String {
        switch question.kind {
        case .bothHaveData: "This iPhone and your iCloud both have data, and they don’t match."
        case .startedOver: "Another phone deleted the old copy and saved a new one. Nothing on this iPhone has changed."
        case .conflict: "Pick which version to use for the details that don’t match. Everything else from both phones is kept."
        case .copyDeleted: "It was removed in iPhone Settings or on another phone. Nothing on this iPhone has changed."
        case .otherICloudAccount: "Your earlier copy is still in the other iCloud account. Do you want to save to the one signed in now?"
        case .someoneElsesICloud: "The iCloud on this iPhone already keeps data for another \(AppName.text) account. Only save here if this iCloud is yours."
        case .phoneCopyDamaged: "iCloud has a copy" + (question.savedAt.map { " from " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "") + ". You can bring it back now."
        }
    }
}

/// Home stays quiet unless iCloud needs the person to do something.
struct ICloudHomeNotice: View {
    @Environment(LedgerStore.self) private var store
    private var text: String? {
        let icloud = store.icloud
        guard icloud.isOn else { return nil }
        if icloud.question != nil { return "iCloud needs your answer" }
        switch icloud.status {
        case .full: return "Your iCloud is full. New changes are only on this iPhone."
        case .needsAppUpdate: return "Update \(AppName.text) to keep saving to iCloud."
        case .working where icloud.lastSaved == nil && !ICloudLedger.hasOwnRecords(store.ledger): return "Checking iCloud for your saved data…"
        default: return nil
        }
    }
    var body: some View {
        if let text {
            NavigationLink { BackupSettingsView() } label: {
                HStack(spacing: 10) {
                    Label(text, systemImage: "icloud").font(.footnote.weight(.medium)).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
                }.foregroundStyle(Ink.heading).padding(.horizontal, 14).frame(minHeight: 44).padding(.vertical, 2)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: 14)).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("icloud-home-notice")
        }
    }
}

/// Copies set aside before a restore or an iCloud choice, so no choice is final.
struct EarlierCopiesView: View {
    struct Copy: Identifiable { var id: URL; var date: Date; var reason: String }
    @Environment(LedgerStore.self) private var store
    @State private var copies: [Copy] = []
    @State private var chosen: Copy?
    @State private var restored = false
    static func find(in root: URL) -> [Copy] {
        let reasons = [ICloudSync.keptCopyPrefix: "Before an iCloud choice", "before-restore-": "Before a restore"]
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return files.compactMap { file in
            guard file.pathExtension == "json", let reason = reasons.first(where: { file.lastPathComponent.hasPrefix($0.key) })?.value else { return nil }
            return Copy(id: file, date: (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast, reason: reason)
        }.sorted { $0.date > $1.date }
    }
    var body: some View {
        PaperForm {
            Section {
                if copies.isEmpty { Text("No earlier copies").foregroundStyle(Ink.muted) }
                ForEach(copies) { copy in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(copy.date.formatted(date: .abbreviated, time: .shortened))
                            Text(copy.reason).font(.footnote).foregroundStyle(Ink.muted)
                        }
                        Spacer()
                        Button("Use") { chosen = copy }.buttonStyle(.bordered).frame(minHeight: 44).disabled(store.bankUpdating)
                    }
                }
                if restored { Text("That copy is now your ledger. Reconnect your bank in Settings to get new updates.").font(.footnote) }
            } footer: { Text("These stay on this iPhone and aren’t in iCloud. Using one replaces your current ledger, which is then kept here too.") }
            .paperListRows()
        }.paperForm().navigationTitle("Earlier Copies")
            .onAppear { copies = Self.find(in: store.root) }
            .confirmationDialog("Use this copy?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }), titleVisibility: .visible) {
                Button("Replace My Ledger", role: .destructive) {
                    guard let copy = chosen else { return }
                    chosen = nil; store.error = nil
                    if let data = try? Data(contentsOf: copy.id) { store.restore(data); restored = store.error == nil } else { store.error = "That copy couldn’t be opened." }
                    copies = Self.find(in: store.root)
                }
                Button("Cancel", role: .cancel) { chosen = nil }
            } message: { Text("Your bank will need to be connected again.") }
    }
}
