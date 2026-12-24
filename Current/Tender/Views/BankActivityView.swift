import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import QuickLook

struct BankActivityRow: View {
    @Environment(LedgerStore.self) private var store
    let transaction: BankTransaction
    var showsIcon = true
    var body: some View {
        HStack(alignment: .top, spacing: Gap.item) {
            if showsIcon {
                MerchantBadge(name: transaction.merchant, logoURL: transaction.logoURL ?? store.merchantLogoURL(for: transaction.merchant))
            }
            VStack(alignment: .leading, spacing: Gap.line) {
                HStack(spacing: 5) {
                    Text(transaction.merchant).font(.subheadline.weight(.semibold))
                    let expense = store.ledger.expenses.first { $0.bankTransactionID == transaction.id }
                    AssistantBadge(origin: expense?.assistantOrigin, edited: expense?.assistantLastEdit ?? store.ledger.bankTransactionDetails?[transaction.id]?.assistantLastEdit)
                }
                Text("\(transaction.displayDate) · \(transaction.pending ? "Pending" : transaction.isTransfer ? "Transfer/payment" : transaction.amountCents < 0 ? "Credit/refund" : "Posted")").font(.caption).foregroundStyle(Ink.muted)
                Text(transaction.relativeDate).font(.caption).foregroundStyle(Ink.muted)
                if store.ledger.expenses.contains(where: { $0.bankTransactionID == transaction.id }) { Label("Matched to expense", systemImage: "checkmark.circle").font(.caption) }
            }
            Spacer()
            Text(transaction.currency == "USD" ? Money.format(transaction.amountCents) : "\(transaction.amountCents) minor units · \(transaction.currency ?? "unknown currency")").font(.subheadline.weight(.semibold)).monospacedDigit()
        }.padding(.vertical, Gap.row).frame(minHeight: 44).contentShape(Rectangle())
    }
}
struct AccountActivityRow: View {
    let entry: AccountActivityEntry
    var body: some View {
        switch entry {
        case .bank(let transaction): BankActivityRow(transaction: transaction)
        case .manual(let expense): ExpenseListRow(expense: expense)
        }
    }
}
struct BankActivityView: View {
    struct PaymentTarget {
        let fixedID: UUID
        let month: Date
    }
    private struct PaymentLink: Identifiable {
        let fixed: FixedExpense
        let month: Date
        var id: UUID { fixed.id }
    }
    var accountID: UUID? = nil
    var paymentTarget: PaymentTarget? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(LedgerStore.self) private var store
    @State private var selectedExpense: Expense?
    @State private var selected: BankTransaction?
    @State private var selectedPayments = Set<String>()
    @State private var showingLink: PaymentLink?
    @State private var linkedDestination: PaymentLink?
    private enum DateRange: String, CaseIterable { case all = "All dates", week = "Last 7 days", month = "Last 30 days", thisMonth = "This month", custom = "Custom dates" }
    @State private var range = DateRange.all
    @State private var customDates = false
    @State private var start = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var end = Date()
    @State private var draftStart = Date()
    @State private var draftEnd = Date()
    private var transactions: [AccountActivityEntry] {
        let today = Calendar.current.startOfDay(for: Date())
        let lower: Date
        switch range {
        case .all: lower = .distantPast
        case .week: lower = Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today
        case .month: lower = Calendar.current.date(byAdding: .day, value: -29, to: today) ?? today
        case .thisMonth: lower = Calendar.current.dateInterval(of: .month, for: today)?.start ?? today
        case .custom: lower = Calendar.current.startOfDay(for: start)
        }
        let upper = range == .custom ? Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end)) ?? .distantFuture : Date.distantFuture
        let source = accountID.map { id in store.ledger.accountActivity(for: store.ledger.accounts.first { $0.id == id }) } ?? store.ledger.activeAccounts.flatMap { store.ledger.accountActivity(for: $0) }
        return source.filter { $0.date >= lower && $0.date < upper }.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }
    var body: some View {
        let expensesByBankID = Dictionary(uniqueKeysWithValues: store.ledger.expenses.compactMap { expense in
            expense.bankTransactionID.map { ($0, expense) }
        })
        let payments = eligiblePayments
        List {
            Section {
                if let id = accountID, let account = store.ledger.accounts.first(where: { $0.id == id }) { Label(account.name, systemImage: "creditcard").font(.headline) }
                Text(paymentTarget == nil
                     ? "Open a posted purchase to choose a category, match a receipt, or link shopping items."
                     : "Select the payments for this expense, then tap Save. Pending payments count once they post.")
                    .font(.footnote).foregroundStyle(Ink.muted)
                if let message = store.bankMessage { Text(message).font(.caption).foregroundStyle(Ink.warning) }
                if range == .custom { Text("\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted))").font(.caption) }
            }.paperListRows()
            if transactions.isEmpty { Text("No transactions in this date range.").paperListRows() }
            ForEach(transactions) { entry in
                let expense = recordedExpense(for: entry, byBankID: expensesByBankID)
                let link = expense.flatMap(paymentLink)
                transactionRow(entry, link: link, canSelect: payments[entry.id] != nil)
                    .paperListRows()
            }
        }.paperForm().paperTitle("Transactions")
            .toolbar {
                if let paymentTarget {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let chosen = selectedPayments.compactMap { payments[$0] }.sorted { $0.id < $1.id }
                            guard chosen.count == selectedPayments.count else { return }
                            if store.update({ ledger in
                                for entry in chosen {
                                    try ledger.linkFixedExpensePayment(entry, to: paymentTarget.fixedID, in: paymentTarget.month)
                                }
                            }) { dismiss() }
                        }.disabled(selectedPayments.isEmpty || !selectedPayments.isSubset(of: Set(payments.keys)))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(DateRange.allCases, id: \.self) { option in
                            Button { if option == .custom { draftStart = start; draftEnd = end; customDates = true } else { range = option } } label: {
                                if option == range { Label(option.rawValue, systemImage: "checkmark") } else { Text(option.rawValue) }
                            }
                        }
                    } label: { Label("Date range", systemImage: "calendar") }
                }
            }
            .sheet(isPresented: $customDates) {
                NavigationStack {
                    PaperForm {
                        DatePicker("From", selection: $draftStart, in: ...draftEnd, displayedComponents: .date)
                        DatePicker("To", selection: $draftEnd, in: draftStart...Date(), displayedComponents: .date)
                    }.paperForm().navigationTitle("Transaction dates")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { customDates = false } }
                            ToolbarItem(placement: .confirmationAction) { Button("Apply") { start = draftStart; end = draftEnd; range = .custom; customDates = false } }
                        }
                }.presentationDetents([.medium])
            }
            .pullToRefresh(.accounts)
            .sheet(item: $selected) { t in NavigationStack { ReviewBankPurchase(transaction: t) } }
            .sheet(item: $selectedExpense) { e in NavigationStack { ExpenseDetail(expense: e) } }
            .alert("Linked transaction", isPresented: Binding(get: { showingLink != nil }, set: { if !$0 { showingLink = nil } }),
                   presenting: showingLink) { link in
                Button("Done", role: .cancel) {}
                Button("Take me there") { linkedDestination = link }
            } message: { link in
                Text("This transaction is linked to \(link.fixed.name).")
            }
            .sheet(item: $linkedDestination) { link in
                NavigationStack { FixedExpenseForm(existing: link.fixed, month: link.month) }
            }
    }

    private var eligiblePayments: [String: SpendingEntry] {
        guard let paymentTarget, let accountID else { return [:] }
        return store.ledger.fixedExpensePaymentCandidates(accountID: accountID, in: paymentTarget.month)
    }

    private func recordedExpense(for entry: AccountActivityEntry, byBankID: [String: Expense]) -> Expense? {
        switch entry {
        case .bank(let transaction): byBankID[transaction.id]
        case .manual(let expense): expense
        }
    }

    private func paymentLink(_ expense: Expense) -> PaymentLink? {
        guard let id = expense.fixedExpenseID,
              let fixed = store.ledger.fixedExpenses(at: expense.date, includeArchived: true).first(where: { $0.id == id }) else { return nil }
        return PaymentLink(fixed: fixed, month: expense.date)
    }

    private func transactionRow(_ entry: AccountActivityEntry, link: PaymentLink?, canSelect: Bool) -> some View {
        let checked = selectedPayments.contains(entry.id)
        return HStack(spacing: 12) {
            if let link {
                Button { showingLink = link } label: { CategoryIcon(symbol: "link", isDecorative: false) }
                    .buttonStyle(.plain).accessibilityLabel("Linked to \(link.fixed.name)")
            } else if paymentTarget != nil {
                Button {
                    if !selectedPayments.insert(entry.id).inserted { selectedPayments.remove(entry.id) }
                } label: {
                    CategoryIcon(symbol: checked ? "checkmark.circle.fill" : "circle", isDecorative: false)
                }.buttonStyle(.plain).disabled(!canSelect)
                    .accessibilityIdentifier("select-payment-" + entry.id)
                    .accessibilityLabel(checked ? "Deselect transaction" : "Select transaction")
                    .accessibilityAddTraits(checked ? .isSelected : [])
            }
            switch entry {
            case .bank(let transaction):
                Button { selected = transaction } label: {
                    BankActivityRow(transaction: transaction, showsIcon: link == nil && paymentTarget == nil)
                }.buttonStyle(.plain).accessibilityIdentifier("bank-transaction-" + transaction.id)
            case .manual(let expense):
                Button { selectedExpense = expense } label: {
                    ExpenseListRow(expense: expense, showsIcon: link == nil && paymentTarget == nil)
                }.buttonStyle(.plain).accessibilityIdentifier("manual-transaction-" + expense.id.uuidString)
            }
        }
    }

}
struct ReviewBankPurchase: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let initialTransaction: BankTransaction
    @State private var category: UUID?
    @State private var match: UUID?
    @State private var fixedExpense: UUID?
    @State private var recurring = false
    @State private var linkingGroceries = false
    init(transaction: BankTransaction) { initialTransaction = transaction }

    private var currentTransaction: BankTransaction? {
        let id = store.ledger.currentBankTransactionID(initialTransaction.id)
        return (store.ledger.bankActivity ?? []).lazy.flatMap(\.transactions).first { $0.id == id }
    }
    private var account: Account? { store.ledger.accounts.first { $0.bankAccountKey == initialTransaction.accountKey } }
    var body: some View {
        Group {
            if let transaction = currentTransaction {
                purchaseForm(transaction)
            } else {
                PaperForm { Text("This transaction is no longer available in the saved bank activity.") }.paperForm()
            }
        }.paperTitle("Review Purchase").toolbar { Button("Done") { dismiss() } }
            .pullToRefresh(.accounts)
    }

    private func purchaseForm(_ transaction: BankTransaction) -> some View {
        let recorded = store.ledger.expenses.contains { $0.bankTransactionID == transaction.id }
        let candidates = store.ledger.expenses.filter {
            $0.accountID == account?.id && $0.bankTransactionID == nil && $0.amount == transaction.amountCents &&
                abs($0.date.timeIntervalSince(transaction.purchaseDate ?? .distantPast)) < 4 * 86400
        }
        return PaperForm {
            Section {
                if let account {
                    Label(account.name, systemImage: "creditcard").font(.headline)
                    if let institution = account.bankDetails?.institutionName { Text(institution).font(.subheadline).foregroundStyle(Ink.muted) }
                } else { Label("Bank account unavailable", systemImage: "creditcard") }
                BankActivityRow(transaction: transaction)
            }.paperListRows()
            if store.ledger.groceryBankPurchase(id: transaction.id) != nil {
                Section(caps: "Shopping plan") {
                    ForEach(store.ledger.groceries.filter { $0.bankPurchaseID == transaction.id }) { item in
                        Label(item.name, systemImage: "link")
                    }
                    Button("Link Shopping Items", systemImage: "basket") { linkingGroceries = true }
                        .accessibilityIdentifier("link-transaction-shopping-items")
                }.paperListRows()
            }
            BankTransactionDetailsEditor(transactionID: transaction.id)
            if transaction.canRecord {
                Button("Create Recurring Payment", systemImage: "repeat") { recurring = true }
            }
            if recorded {
                Text(transaction.pending ? "Linked as a pending payment." : "This transaction is already linked to an expense.")
                if let expense = store.ledger.expenses.first(where: { $0.bankTransactionID == transaction.id }) {
                    if !transaction.canRecord && expense.fixedExpenseID != nil {
                        Button("Unlink Fixed Expense") {
                            if store.update({ try $0.unlinkFixedBankPayment(expenseID: expense.id, transactionID: transaction.id) }) { dismiss() }
                        }
                    } else {
                        NavigationLink("Edit envelope or fixed expense") { ExpenseDetail(expense: expense) }
                    }
                }
            }
            else if !transaction.canRecord { Text("Only posted USD purchases can become an expense. Pending entries may change; credits and transfers are shown here without increasing spending.") }
            else if account?.isArchived == true { Text("This card was removed from your wallet. Restore it in Settings → Accounts to record a new purchase.") }
            else if account == nil { Text("Import this bank account from Settings → Accounts.") }
            else {
                Section {
                    if !candidates.isEmpty {
                        Picker("Receipt match", selection: $match) {
                            Text("Record as a new expense").tag(UUID?.none)
                            ForEach(candidates) { Text("\($0.merchant) · \($0.date.formatted(date: .abbreviated, time: .omitted))").tag(Optional($0.id)) }
                        }
                        Text("Possible matches have the same account and amount within four days. Choose the correct existing purchase to avoid counting it twice.").font(.footnote)
                    }
                    Picker("Category", selection: $category) { Text("Choose").tag(UUID?.none); ForEach(store.ledger.categories) { Text($0.name).tag(Optional($0.id)) } }
                    if let date = candidates.first(where: { $0.id == match })?.date ?? transaction.purchaseDate,
                       !store.ledger.fixedExpenses(at: date).isEmpty || fixedExpense != nil { FixedExpensePicker(selection: $fixedExpense, date: date) }
                    Button(match == nil ? "Add to Expenses" : "Match Existing Expense") {
                        guard let category else { return }
                        if store.update({ ledger in
                            try ledger.recordBankPurchase(transaction, categoryID: category, matching: match)
                            if let index = ledger.expenses.firstIndex(where: { $0.bankTransactionID == transaction.id }) { ledger.expenses[index].fixedExpenseID = fixedExpense }
                        }) { dismiss() }
                    }.disabled(category == nil)
                } header: { SectionTitle("Review") } footer: { Text("No balance deduction. Bank-created expenses follow later bank corrections; matched manual receipts retain your entered values.") }
            }
        }.paperForm()
            .onAppear {
                let receipt = store.ledger.exactManualMatch(for: transaction)
                if category == nil { category = receipt?.categoryID ?? store.ledger.suggestedCategory(for: transaction)?.id }
                if match == nil { match = receipt?.id }
            }
            .onChange(of: match) { _, id in
                let receipt = candidates.first { $0.id == id }
                if let receipt { category = receipt.categoryID }
                fixedExpense = receipt?.fixedExpenseID
            }
            .onChange(of: candidates.map(\.id)) { _, ids in
                if let match, !ids.contains(match) { self.match = nil }
            }
            .sheet(isPresented: $linkingGroceries) {
                NavigationStack { TransactionGroceryPicker(transactionID: transaction.id) }
            }
            .sheet(isPresented: $recurring) {
                NavigationStack { RecurringForm(suggestion: SubscriptionSuggestion(id: transaction.id, merchant: transaction.merchant,
                    amount: transaction.amountCents, cycle: .monthly,
                    nextDue: Calendar.current.date(byAdding: .month, value: 1, to: transaction.purchaseDate ?? Date()) ?? Date(), occurrences: 1,
                    logoURL: transaction.logoURL)) }
            }
    }
}

struct BankTransactionDetailsEditor: View {
    @Environment(LedgerStore.self) private var store
    let transactionID: String
    @State private var note = ""
    @State private var files: [String] = []
    @State private var initialized = false
    @State private var photo: PhotosPickerItem?
    @State private var camera = false
    @State private var importing = false
    @State private var loading = false
    @State private var preview: URL?
    @State private var message: String?
    @State private var savedNote = ""
    private var currentID: String { store.ledger.currentBankTransactionID(transactionID) }
    var body: some View {
        Section(caps: "Notes") {
            TextField("Add details about this transaction", text: $note, prompt: .hint("Add details about this transaction"), axis: .vertical)
                .lineLimit(3...8).accessibilityIdentifier("bank-transaction-note")
            Button("Save Note") {
                if persist(files: files) { savedNote = note; message = "Note saved." }
            }.disabled(note == savedNote || note.count > 10_000 || loading)
            if note.count > 10_000 { Text("Keep notes under 10,000 characters.").foregroundStyle(Ink.warning) }
        }.onAppear { loadDetails() }
        Section {
            ForEach(files, id: \.self) { file in
                HStack {
                    Button { preview = store.attachmentURL(file) } label: {
                        Label("View receipt \((files.firstIndex(of: file) ?? 0) + 1)", systemImage: "doc.text")
                    }
                    Spacer()
                    Button(role: .destructive) {
                        let remaining = files.filter { $0 != file }
                        if persist(files: remaining) { files = remaining; savedNote = note; message = "Receipt detached." }
                    } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }
                        .accessibilityLabel("Detach receipt \((files.firstIndex(of: file) ?? 0) + 1)")
                }.buttonStyle(.borderless)
            }
            PhotosPicker(selection: $photo, matching: .images) { Label("Choose Receipt Photo", systemImage: "photo") }
                .disabled(loading || files.count >= 20)
            if CameraPicker.isAvailable {
                Button { camera = true } label: { Label("Take Receipt Photo", systemImage: "camera") }
                    .disabled(loading || files.count >= 20)
            }
            Button { importing = true } label: { Label("Attach Receipt PDF or Image", systemImage: "paperclip") }
                .disabled(loading || files.count >= 20)
            if loading { ProgressView("Saving receipt…") }
            if let message { Text(message).font(.footnote) }
        } header: { SectionTitle("Receipts") } footer: {
            Text("The system photo picker shares only images you select. Receipts save to this transaction without creating an expense or changing your balance. Up to 20 receipts, 20 MB each.")
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { @MainActor in
                loading = true; defer { loading = false; photo = nil }
                do { if let data = try await item.loadTransferable(type: Data.self) { attach(data, pdf: false) } }
                catch { message = "Couldn’t load this photo. Try again." }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, size <= 20_000_000 else { message = "Choose a receipt under 20 MB."; return }
                attach(try Data(contentsOf: url), pdf: url.pathExtension.lowercased() == "pdf")
            } catch { message = "Couldn’t open this receipt. Try again." }
        }
        .sheet(isPresented: $camera) { CameraPicker { data in attach(data, pdf: false) } }
        .quickLookPreview($preview)
    }
    private func loadDetails() {
        guard !initialized else { return }; initialized = true
        let details = store.ledger.bankTransactionDetails?[currentID]
        note = details?.note ?? ""; savedNote = note; files = details?.attachments ?? []
    }
    private func persist(files: [String]) -> Bool {
        let success = store.update { try $0.saveBankTransactionDetails(BankTransactionDetails(note: note, attachments: files), for: transactionID) }
        if !success { message = "Couldn’t save your changes. Try again." }
        return success
    }
    private func attach(_ data: Data, pdf: Bool) {
        guard files.count < 20, data.count <= 20_000_000, !data.isEmpty else { message = "Choose a receipt under 20 MB; up to 20 receipts per transaction."; return }
        let bytes: Data
        if pdf {
            guard data.starts(with: Data("%PDF-".utf8)) else { message = "Choose a valid PDF."; return }
            bytes = data
        } else {
            guard let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.85), jpeg.count <= 20_000_000 else {
                message = "Choose a supported photo under 20 MB."; return
            }
            bytes = jpeg
        }
        do {
            let name = try store.attach(bytes, extension: pdf ? "pdf" : "jpg")
            let next = files + [name]
            if persist(files: next) { files = next; savedNote = note; message = "Receipt saved." }
            else { try? FileManager.default.removeItem(at: store.attachmentURL(name)) }
        } catch { message = "Couldn’t save the receipt. Check available storage and try again." }
    }
}

extension BankTransaction {
    var displayDate: String {
        guard let date = purchaseDate else { return self.date }
        let formatter = DateFormatter(); formatter.dateFormat = "d MMMM yyyy"
        return formatter.string(from: date)
    }
    var relativeDate: String {
        guard let date = purchaseDate else { return "" }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days > 1 { return "\(days) days ago" }
        return "In \(-days) days"
    }
}
