import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import QuickLook
import ImageIO

struct ActivityView: View {
    var body: some View { ReportView() }
}

struct ExpenseListRow: View {
    @Environment(LedgerStore.self) private var store
    let expense: Expense
    var showsIcon = true
    private var category: BudgetCategory? { store.ledger.categories.first { $0.id == expense.categoryID } }
    var body: some View {
        HStack(alignment: .top, spacing: Gap.item) {
            if showsIcon { MerchantBadge(name: expense.merchant, logoURL: store.merchantLogoURL(for: expense.merchant)) }
            VStack(alignment: .leading, spacing: Gap.line) {
                HStack(spacing: 5) { Text(expense.merchant).font(.subheadline.weight(.semibold)); AssistantBadge(origin: expense.assistantOrigin, edited: expense.assistantLastEdit) }
                Text("\(category?.name ?? "Unknown") · \(expense.date.formatted(.dateTime.month(.abbreviated).day()))").font(.caption).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: Gap.line) {
                Text("−\(Money.format(expense.amount))").font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize()
                if expense.attachment != nil { Image(systemName: "paperclip").font(.caption).accessibilityLabel("Bill attached") }
            }
        }.padding(.vertical, Gap.row).frame(minHeight: 44).contentShape(Rectangle())
    }
}

struct CategoryReviewView: View {
    enum Scope {
        case envelope(UUID), unassigned, fixed

        func includes(_ entry: SpendingEntry) -> Bool {
            switch self {
            case .envelope(let id): entry.categoryID == id && entry.fixedExpenseID == nil
            case .unassigned: entry.categoryID == nil && entry.fixedExpenseID == nil
            case .fixed: entry.fixedExpenseID != nil
            }
        }
    }

    @Environment(LedgerStore.self) private var store
    let scope: Scope
    let interval: DateInterval
    @State private var selected: Expense?
    @State private var selectedBank: BankTransaction?
    @State private var billsOnly = false
    private var title: String {
        switch scope {
        case .envelope(let id): store.ledger.categories.first { $0.id == id }?.name ?? "Envelope"
        case .unassigned: "Needs an envelope"
        case .fixed: "Fixed expense payments"
        }
    }
    var body: some View {
        let entries = store.ledger.spendingEntries(in: interval).filter(scope.includes)
        let expenses = Dictionary(uniqueKeysWithValues: store.ledger.expenses.map { ($0.id, $0) })
        let bank = Dictionary(uniqueKeysWithValues: store.ledger.reviewableBankPurchases.map { ($0.id, $0) })
        let billIDs = Set(entries.filter { entry in
            entry.expenseID.flatMap { expenses[$0]?.attachment } != nil ||
                entry.bankTransactionID.flatMap { store.ledger.bankTransactionDetails?[$0]?.attachments.isEmpty } == false
        }.map(\.id))
        let displayed = billsOnly ? entries.filter { billIDs.contains($0.id) } : entries
        PaperScreen {
            Text("\(interval.start.formatted(date: .abbreviated, time: .omitted)) – \(interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))")
                .font(.subheadline).foregroundStyle(Ink.muted)
            PaperCard {
                AmountRow(label: "Spent in this period", amount: entries.reduce(0) { $0 + $1.amount })
                Text("\(entries.count) purchases · \(billIDs.count) with bills").font(.caption).foregroundStyle(Ink.muted)
                Toggle("Show attached bills only", isOn: $billsOnly)
            }
            if displayed.isEmpty {
                EmptyNote(symbol: "receipt", title: billsOnly ? "No attached bills" : "No purchases in this period", message: billsOnly ? "Turn off the bill filter to see all purchases." : "")
            }
            ForEach(displayed) { entry in
                if let expense = entry.expenseID.flatMap({ expenses[$0] }) {
                    Button { selected = expense } label: { ExpenseListRow(expense: expense) }.buttonStyle(.plain)
                } else if let transaction = entry.bankTransactionID.flatMap({ bank[$0] }) {
                    Button { selectedBank = transaction } label: { BankActivityRow(transaction: transaction) }.buttonStyle(.plain)
                }
            }
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .pullToRefresh(.planning)
            .sheet(item: $selected) { expense in NavigationStack { ExpenseDetail(expense: expense) } }
            .sheet(item: $selectedBank) { transaction in NavigationStack { ReviewBankPurchase(transaction: transaction) } }
    }
}
struct ExpenseForm: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var initialAmount: String = ""
    var initialCategory: UUID? = nil
    var initialAccount: UUID? = nil
    var initialMerchant: String = ""
    var groceryID: UUID? = nil
    var initialFixedExpenseID: UUID? = nil
    @State private var fixedExpense: UUID?
    @State private var showAccounts = false
    @State private var cash = false
    @State private var cashAccount: UUID?
    @State private var receipt = ReceiptDetails()
    @State private var hasReceipt = false
    @State private var initialized = false
    @State private var merchant = ""
    @State private var amount = ""
    @State private var category: UUID?
    @State private var account: UUID?
    @State private var date = Date()
    @State private var note = ""
    @State private var deductFromBalance = true
    @State private var photo: PhotosPickerItem?
    @State private var attachment: Data?
    @State private var attachmentExt = "jpg"
    @State private var imported = false
    @State private var camera = false
    @State private var reading = false
    @State private var readError: String?
    private var valid: Bool { !merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (Money.cents(amount) ?? 0) > 0 && category != nil && (cash || account != nil) && !reading }
    var body: some View {
        PaperForm {

            Section(caps: "Expense") {
                TenderField("Merchant or description", text: $merchant)
                TenderField("Amount (USD)", text: $amount, numeric: true)
                Picker("Category", selection: $category) { Text("Choose").tag(UUID?.none); ForEach(store.ledger.categories) { Text($0.name).tag(Optional($0.id)) } }
                if !store.ledger.fixedExpenses(at: date).isEmpty || fixedExpense != nil { FixedExpensePicker(selection: $fixedExpense, date: date) }
                Menu {
                    ForEach(store.ledger.activeAccounts) { source in
                        Button(source.name + (source.isCash == true ? " · Cash" : source.bankAccountKey == nil ? " · Offline" : " · Bank")) {
                            account = source.id; cash = source.isCash == true
                            if cash { cashAccount = source.id }
                            deductFromBalance = cash || source.bankAccountKey == nil
                        }
                    }
                    if !store.ledger.activeAccounts.contains(where: { $0.isCash == true }) {
                        Button("Cash wallet") { cash = true; cashAccount = nil; deductFromBalance = true }
                    }
                    PaperDivider()
                    Button("Add account…", systemImage: "plus.circle") { showAccounts = true }
                } label: {
                    HStack {
                        Text("Paid from")
                        Spacer()
                        Text(cash ? (store.ledger.accounts.first { $0.id == cashAccount }?.name ?? "Cash wallet") : (store.ledger.accounts.first { $0.id == account }?.name ?? "Choose"))
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }.frame(minHeight: 44)
                }.accessibilityIdentifier("expense-paid-from")
                if cash && cashAccount == nil { Text("A cash wallet will be created when you save. Set its opening balance in Accounts & Cash.").font(.footnote) }
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                TenderField("Notes", text: $note, axis: .vertical)
            }
            Section { Toggle("Deduct from current balance", isOn: $deductFromBalance) } footer: { Text("Leave this off for a purchase already reflected in a bank balance. Cash purchases deduct only from your cash wallet; set its opening balance in Settings → Accounts.") }
            if hasReceipt { ReceiptSummary(details: $receipt) }
            Section {
                PhotosPicker(selection: $photo, matching: .images) { Label("Choose Bill Photo", systemImage: "photo") }
                if CameraPicker.isAvailable { Button { camera = true } label: { Label("Photograph Bill", systemImage: "camera") } }
                Button { imported = true } label: { Label("Attach PDF or Image", systemImage: "doc.badge.plus") }
                if reading { ProgressView("Reading bill on device…") }
                if attachment != nil { Label("Bill attached (\(attachmentExt.uppercased()))", systemImage: "checkmark.circle"); Button("Remove Attachment", role: .destructive) { attachment = nil; receipt = ReceiptDetails(); hasReceipt = false } }
                if let readError { Text(readError).foregroundStyle(Ink.warning) }
            } header: { SectionTitle("Paper trail") } footer: { Text("The system photo picker shares only images you select. Photos prefill recognized details for review. Check the total, date and payment method before saving. The receipt image is retained; PDFs are retained as attachments. Recognition runs on device.") }
        }.paperForm().navigationTitle("Add manual expense").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!valid) } }
            .onAppear { guard !initialized else { return }; initialized = true; fixedExpense = initialFixedExpenseID; amount = initialAmount; merchant = initialMerchant; category = initialCategory; account = initialAccount ?? store.ledger.activeAccounts.first(where: { $0.isCash != true })?.id; cash = store.ledger.activeAccounts.first(where: { $0.id == initialAccount })?.isCash == true; cashAccount = cash ? initialAccount : store.ledger.activeAccounts.first(where: { $0.isCash == true })?.id; deductFromBalance = cash || store.ledger.activeAccounts.first(where: { $0.id == account })?.bankAccountKey == nil }
            .onChange(of: account) { _, id in deductFromBalance = store.ledger.activeAccounts.first(where: { $0.id == id })?.bankAccountKey == nil }
            .onChange(of: date) { _, date in
                if let fixedExpense, !store.ledger.fixedExpenses(at: date).contains(where: { $0.id == fixedExpense }) { self.fixedExpense = nil }
            }
            .onChange(of: cash) { _, value in deductFromBalance = value || store.ledger.activeAccounts.first(where: { $0.id == account })?.bankAccountKey == nil }
            .onChange(of: photo) { _, item in Task { do { if let data = try await item?.loadTransferable(type: Data.self) { await handlePhoto(data) } } catch { readError = "Couldn’t load this photo. Choose another image." } } }
            .fileImporter(isPresented: $imported, allowedContentTypes: [.pdf, .image]) { result in
                do {
                    let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    guard data.count <= 20_000_000 else { readError = "Choose a bill under 20 MB."; return }
                    if url.pathExtension.lowercased() == "pdf" { attachment = data; attachmentExt = "pdf"; receipt = ReceiptDetails(); hasReceipt = false }
                    else { Task { await handlePhoto(data) } }
                } catch { readError = "Couldn’t open this bill. Try choosing it again." }
            }
            .sheet(isPresented: $showAccounts) { NavigationStack { AccountForm().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showAccounts = false } } } } }
            .sheet(isPresented: $camera) { CameraPicker { data in Task { await handlePhoto(data) } } }
    }
    private func handlePhoto(_ data: Data) async {
        guard data.count <= 20_000_000, UIImage(data: data) != nil else { readError = "Choose a supported photo under 20 MB."; return }
        attachment = data
        receipt = ReceiptDetails(); hasReceipt = false
        if let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) { attachmentExt = UTType(type as String)?.preferredFilenameExtension ?? "jpg" }
        else { attachmentExt = "jpg" }; reading = true; readError = nil
        defer { reading = false }
        do {
            let text = try await ReceiptOCR.read(data)
            receipt = ReceiptParser.parse(text); hasReceipt = true
            if let value = receipt.merchant { merchant = value }
            if let value = receipt.total { amount = Money.input(value) }
            if let value = receipt.date, value <= Date() { date = value }
            if let payment = receipt.payment { cash = payment.lowercased().hasPrefix("cash") }
            if text.isEmpty { readError = "No text found. Enter the details manually; your image is attached." }
        }
        catch { readError = "Text couldn’t be read. Your photo is still attached." }
    }
    private func save() {
        guard valid, let cents = Money.cents(amount), let category else { return }
        var file: String?
        do { if let attachment { file = try store.attach(attachment, extension: attachmentExt) } }
        catch { readError = "Couldn’t save the attachment. Free storage and try again."; return }
        if store.update({ ledger in
            if let groceryID {
                guard let grocery = ledger.groceries.first(where: { $0.id == groceryID }), grocery.purchasedAt == nil else {
                    throw LedgerError.staleEdit
                }
            }
            let paidFrom: UUID
            if cash {
                if let wallet = ledger.activeAccounts.first(where: { $0.isCash == true && ($0.id == cashAccount || cashAccount == nil) }) { paidFrom = wallet.id }
                else { let wallet = Account(name: "Cash wallet", available: 0, isCash: true); ledger.accounts.append(wallet); paidFrom = wallet.id }
            } else { guard let account else { throw LedgerError.invalidExpense }; paidFrom = account }
            var reviewedReceipt = receipt; reviewedReceipt.merchant = merchant; reviewedReceipt.total = cents; reviewedReceipt.date = date
            if cash { reviewedReceipt.payment = "Cash" }
            let expense = Expense(merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines), amount: cents, categoryID: category, accountID: paidFrom, date: date, note: note, attachment: file, receipt: hasReceipt ? reviewedReceipt : nil, fixedExpenseID: fixedExpense)
            try ledger.record(expense, deductFromBalance: deductFromBalance)
            if let groceryID, let i = ledger.groceries.firstIndex(where: { $0.id == groceryID }) {
                ledger.groceries[i].expenseID = expense.id; ledger.groceries[i].purchasedAt = date; ledger.groceries[i].checked = true; ledger.groceries[i].remind = false
            }
        }) { Task { await store.refreshReminders() }; dismiss() }
        else if let file { try? FileManager.default.removeItem(at: store.attachmentURL(file)) }
    }
}
struct ExpenseDetail: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var expense: Expense
    private var currentExpense: Expense { store.ledger.expenses.first { $0.id == expense.id } ?? expense }
    @State private var editingPurchase = false
    @State private var category: UUID?
    @State private var fixedExpense: UUID?
    @State private var preview: URL?
    @State private var deleting = false
    var body: some View {
        PaperForm {
            Section {
                LabeledContent("Merchant", value: currentExpense.merchant); LabeledContent("Amount", value: Money.format(currentExpense.amount)); LabeledContent("Date", value: currentExpense.date.formatted(date: .abbreviated, time: .omitted)); LabeledContent("Account", value: store.ledger.accounts.first { $0.id == currentExpense.accountID }?.name ?? "Unknown")
                AssistantBadge(origin: currentExpense.assistantOrigin, edited: currentExpense.assistantLastEdit, compact: false)
                if currentExpense.importedFromBank != true { Button("Edit Purchase", systemImage: "pencil") { editingPurchase = true }.accessibilityIdentifier("edit-manual-purchase") }
            }
            Section(caps: "Category") {
                Picker("Envelope", selection: $category) { ForEach(store.ledger.categories) { Text($0.name).tag(Optional($0.id)) } }
                if !store.ledger.fixedExpenses(at: expense.date).isEmpty || fixedExpense != nil { FixedExpensePicker(selection: $fixedExpense, date: expense.date) }
                Button("Save Category") {
                    if store.update({ ledger in
                        guard let i = ledger.expenses.firstIndex(where: { $0.id == expense.id }), let category else { throw LedgerError.staleEdit }
                        let saved = ledger.expenses[i]
                        if fixedExpense == nil, saved.fixedExpenseID != nil, let bankID = saved.bankTransactionID,
                           let transaction = (ledger.bankActivity ?? []).lazy.flatMap(\.transactions).first(where: { $0.id == bankID }),
                           !transaction.canRecord {
                            ledger.expenses[i].categoryID = category
                            try ledger.unlinkFixedBankPayment(expenseID: saved.id, transactionID: bankID)
                        } else {
                            ledger.expenses[i].categoryID = category
                            ledger.expenses[i].fixedExpenseID = fixedExpense
                        }
                    }) { dismiss() }
                }
                Text("Fixed-expense payments reduce that month's reserve and do not consume an envelope allocation. All purchases remain in Activity.").font(.caption)
            }
            if let receipt = expense.receipt { ReceiptSummary(details: .constant(receipt), editable: false) }
            if !currentExpense.note.isEmpty { Section(caps: "Notes & extracted text") { Text(currentExpense.note).textSelection(.enabled) } }
            if let attachment = expense.attachment { Section(caps: "Bill") { Button("View Attached Bill") {
                let url = store.attachmentURL(attachment)
                if FileManager.default.fileExists(atPath: url.path) { preview = url } else { store.error = "This bill image isn’t on this device. Restore a complete backup that includes this attachment. Ledger-only exports do not include images." }
            } } }
            Section { Button("Delete Expense", role: .destructive) { deleting = true } } footer: { Text("Deleting reverses a balance deduction only if you haven’t replaced that account’s balance snapshot since recording it.") }
        }.paperForm().navigationTitle("Expense").navigationBarTitleDisplayMode(.inline).onAppear { category = expense.categoryID; fixedExpense = expense.fixedExpenseID }
            .pullToRefresh(.accounts)
            .onChange(of: currentExpense) { previous, updated in
                if category == previous.categoryID { category = updated.categoryID }
                if fixedExpense == previous.fixedExpenseID { fixedExpense = updated.fixedExpenseID }
            }
            .onChange(of: store.ledger.expenses.contains { $0.id == expense.id }) { _, available in
                if !available { dismiss() }
            }
            .toolbar { Button("Done") { dismiss() } }.quickLookPreview($preview)
            .navigationDestination(isPresented: $editingPurchase) { ManualExpenseEditor(original: currentExpense) }
            .confirmationDialog("Delete this expense? Any still-applicable cash deduction will be reversed.", isPresented: $deleting, titleVisibility: .visible) { Button("Delete Expense", role: .destructive) {
                if store.update({ $0.archiveExpense(expense.id) }) { dismiss() }
            }.accessibilityIdentifier("confirm-archive-expense") }
    }
}
struct ManualExpenseEditor: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var original: Expense
    @State private var merchant = ""
    @State private var amount = ""
    @State private var date = Date()
    @State private var category: UUID?
    @State private var note = ""
    var body: some View {
        PaperForm {
            Section {
                TenderField("Merchant", text: $merchant).accessibilityIdentifier("edit-expense-merchant")
                TenderField("Amount (USD)", text: $amount, numeric: true).accessibilityIdentifier("edit-expense-amount")
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                Picker("Envelope", selection: $category) { ForEach(store.ledger.categories) { Text($0.name).tag(Optional($0.id)) } }
                TextField("Notes", text: $note, prompt: .hint("Notes"), axis: .vertical).lineLimit(3...8)
            } footer: { Text("Changing the amount adjusts the account balance only if this purchase was deducted from its current snapshot. Otherwise it corrects the history without charging it again. Receipts and source attribution are kept.") }
        }.paperForm().navigationTitle("Edit Purchase").navigationBarTitleDisplayMode(.inline)
            .onAppear { merchant = original.merchant; amount = Money.input(original.amount); date = original.date; category = original.categoryID; note = original.note }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    guard let cents = Money.cents(amount), let category else { return }
                    if store.update({ try $0.editManualExpense(original: original, merchant: merchant, amount: cents, date: date, categoryID: category, note: note) }) { dismiss() }
                }.disabled(merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (Money.cents(amount) ?? 0) <= 0 || category == nil).accessibilityIdentifier("save-edited-purchase") }
            }
    }
}
struct CameraCapture: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    var onCapture: (Data) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController { let vc = UIImagePickerController(); vc.sourceType = .camera; vc.delegate = context.coordinator; return vc }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraCapture
        init(parent: CameraCapture) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.8) { parent.onCapture(data) }; parent.dismiss() }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

struct ReceiptSummary: View {
    @Binding var details: ReceiptDetails
    var editable = true
    @State private var editing: ReceiptLine?
    var body: some View {
        Section(caps: "Recognized receipt · review") {
            if editable {
                TenderField("Payment details (type and last four only)", text: Binding(get: { details.payment ?? "" }, set: { details.payment = $0 }))
            } else if let payment = details.payment { LabeledContent("Payment", value: payment) }
            LabeledContent("Recognized item count", value: "\(details.itemCount)")
            ForEach(details.items) { item in
                Button { if editable { editing = item } } label: {
                    HStack { Text("\(item.quantity) × \(item.name)"); Spacer(); Text(Money.format(item.total)).monospacedDigit(); if editable { Image(systemName: "pencil") } }
                }.buttonStyle(.plain)
            }
            Text("OCR may miss items, quantities, discounts or tax. Tap an item to correct it before saving. The expense total above is the amount recorded; line items are a reference, not a second deduction.").font(.footnote).foregroundStyle(Ink.muted)
        }.sheet(item: $editing) { line in
            NavigationStack { ReceiptLineEditor(line: line) { replacement in
                if let index = details.items.firstIndex(where: { $0.id == replacement.id }) { details.items[index] = replacement }
            } }
        }
    }
}
struct ReceiptLineEditor: View {
    @Environment(\.dismiss) private var dismiss
    let line: ReceiptLine
    var save: (ReceiptLine) -> Void
    @State private var name = ""
    @State private var price = ""
    @State private var quantity = 1
    var body: some View {
        PaperForm {
            TenderField("Item", text: $name)
            Stepper("Quantity: \(quantity)", value: $quantity, in: 1...999)
            TenderField("Line total (USD)", text: $price, numeric: true)
        }.paperForm().navigationTitle("Receipt Item")
            .onAppear { name = line.name; price = Money.input(line.total); quantity = line.quantity }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") {
                    guard let amount = Money.cents(price), amount > 0 else { return }
                    var copy = line; copy.name = name; copy.quantity = quantity; copy.total = amount; save(copy); dismiss()
                }.disabled(name.isEmpty || (Money.cents(price) ?? 0) <= 0) }
            }
    }
}
