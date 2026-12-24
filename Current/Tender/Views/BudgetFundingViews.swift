import SwiftUI

struct FixedExpensePicker: View {
    @Environment(LedgerStore.self) private var store
    @Binding var selection: UUID?
    let date: Date
    var body: some View {
        Picker("Fixed expense", selection: $selection) {
            Text("Envelope purchase").tag(UUID?.none)
            ForEach(store.ledger.fixedExpenses(at: date, includeArchived: true).filter { $0.archivedAt == nil || $0.id == selection }) {
                Text($0.name + ($0.archivedAt == nil ? "" : " (archived)")).tag(Optional($0.id))
            }
        }
    }
}

struct BudgetFundingSummary: View {
    @Environment(LedgerStore.self) private var store
    var showBudgetCapacity = true
    var body: some View {
        VStack(alignment: .leading, spacing: Gap.item) {
            Text("Money available").font(.headline)
            if !showBudgetCapacity { Text("Current account balances").font(.caption).foregroundStyle(Ink.muted) }
            let accounts = store.ledger.activeAccounts
            ForEach(accounts.filter { $0.isCash != true } + accounts.filter { $0.isCash == true }) { account in
                AmountRow(label: account.name, amount: account.available)
            }
            if accounts.isEmpty { Text("Add an account or cash balance in Settings to fund your budget.").font(.footnote).foregroundStyle(Ink.muted) }
            if showBudgetCapacity {
                PaperDivider()
                AmountRow(label: "Unpaid fixed expenses", amount: store.ledger.fixedReserve())
                AmountRow(label: "Available for budgeting", amount: store.ledger.budgetCapacity())
                    .accessibilityIdentifier("budget-capacity")
            }
            if store.bankIsOffline || store.bankMessage != nil { Text("Bank information may be outdated. Review balances before allocating.").font(.caption).foregroundStyle(Ink.warning) }
        }
    }
}

struct FixedExpenseForm: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var existing: FixedExpense?
    var month = Date()
    @State private var name = ""
    @State private var amount = ""
    @State private var paymentAccountID: UUID?
    @State private var deleting = false
    private var cents: Int64? { Money.cents(amount) }
    private var cleaned: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var currentMonth: Date { store.ledger.month(calendar: MonthlyBudgetPlan.calendar).start }
    var body: some View {
        PaperForm {
            Section {
                TenderField("Name, such as Rent", text: $name).accessibilityIdentifier("fixed-expense-name")
                TenderField("Monthly amount (USD)", text: $amount, numeric: true).accessibilityIdentifier("fixed-expense-amount")
                Picker("Pay using", selection: $paymentAccountID) {
                    Text("Any account").tag(UUID?.none)
                    ForEach(store.ledger.activeAccounts) { account in
                        Text(account.name).tag(Optional(account.id))
                    }
                    if let paymentAccountID, !store.ledger.activeAccounts.contains(where: { $0.id == paymentAccountID }) {
                        Text("Account unavailable").tag(Optional(paymentAccountID))
                    }
                }
            } footer: { Text("This reserve applies to \(month.formatted(.dateTime.month(.wide).year())).") }
            if let existing, let latest = store.ledger.fixedExpenses(at: month, includeArchived: true).first(where: { $0.id == existing.id }) {
                Section {
                    AmountRow(label: "Payments recorded", amount: store.ledger.fixedPaid(latest, at: month))
                    let pending = store.ledger.fixedPending(latest, at: month)
                    if pending > 0 { AmountRow(label: "Pending payments", amount: pending) }
                    AmountRow(label: "Still reserved", amount: store.ledger.fixedOutstanding(latest, at: month))
                    if latest.archivedAt == nil && latest.paidExternally == true {
                        Button("Undo paid status", systemImage: "arrow.uturn.backward") {
                            store.update { try $0.setFixedExpensePaid(latest.id, paid: false, in: month) }
                        }
                    }
                } header: {
                    Text(month, format: Date.FormatStyle(calendar: MonthlyBudgetPlan.calendar).month(.wide).year())
                }
                if latest.archivedAt == nil && month <= currentMonth {
                    Section {
                        Text("Link transaction").font(.subheadline.weight(.semibold))
                        let accounts = store.ledger.activeAccounts
                        ForEach(accounts.filter { $0.isCash != true } + accounts.filter { $0.isCash == true }) { account in
                            NavigationLink {
                                BankActivityView(accountID: account.id, paymentTarget: .init(fixedID: latest.id, month: month))
                            } label: {
                                Label(account.name, systemImage: account.isCash == true ? "banknote" : "creditcard")
                            }
                        }
                        if accounts.isEmpty { Text("Add an account in Settings to link its transactions.") }
                    } header: {
                        Text("Paid from")
                    } footer: {
                        Text("Link one or more existing transactions from an account.")
                    }
                }
                if latest.archivedAt == nil {
                    Section { Button("Delete Fixed Expense", role: .destructive) { deleting = true } }
                }
            }
        }.paperForm().navigationTitle(existing == nil ? "Add Fixed Expense" : "Fixed Expense").navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let existing {
                    name = existing.name
                    amount = Money.input(existing.amount)
                    paymentAccountID = existing.paymentAccountID
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let cents else { return }
                        if store.update({ ledger in
                            var fixed = FixedExpense(name: cleaned, amount: cents)
                            if let existing {
                                guard let latest = ledger.fixedExpenses(at: month).first(where: { $0.id == existing.id }) else {
                                    throw LedgerError.staleEdit
                                }
                                fixed = latest
                            }
                            fixed.name = cleaned
                            fixed.amount = cents
                            fixed.paymentAccountID = paymentAccountID
                            try ledger.saveFixedExpense(fixed, for: month)
                        }) { dismiss() }
                    }.disabled(existing?.archivedAt != nil || cleaned.isEmpty || cleaned.count > 80 || (cents ?? 0) <= 0)
                        .accessibilityIdentifier("save-fixed-expense")
                }
            }
            .confirmationDialog("Delete this fixed expense?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if store.update({ ledger in
                        guard let existing, var fixed = ledger.fixedExpenses(at: month).first(where: { $0.id == existing.id }) else {
                            throw LedgerError.staleEdit
                        }
                        fixed.archivedAt = Date()
                        try ledger.saveFixedExpense(fixed, for: month)
                    }) { dismiss() }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Its payments stay in your history. Restore the reserve from Settings → Archive.") }
    }
}

struct MonthlyPaymentsReview: View {
    @Environment(LedgerStore.self) private var store
    var initialMonth = Date()
    @State private var offset = 0
    @State private var bank: BankTransaction?
    @State private var manual: Expense?
    @State private var result: String?
    private var date: Date { Calendar.current.date(byAdding: .month, value: offset, to: initialMonth)! }
    private var interval: DateInterval { store.ledger.month(at: date) }
    var body: some View {
        let entries = store.ledger.spendingEntries(in: interval)
        let suggestions = store.ledger.suggestedPurchases(in: interval)
        List {
            Section {
                PaperPeriodHeader {
                    PaperMonthTitle(month: date)
                } controls: {
                    HStack(spacing: 0) {
                        PaperPeriodArrow(symbol: "chevron.backward", label: "Previous payment month") { offset -= 1 }
                        PaperPeriodArrow(symbol: "chevron.forward", label: "Next payment month") { offset += 1 }
                            .disabled(interval.end > Date())
                    }
                }
                AmountRow(label: "Posted spending", amount: entries.reduce(0) { $0 + $1.amount })
                Text("Review purchases individually, choose an envelope, or link a fixed expense. Transfers, credits and pending bank entries are excluded. Matching a manual receipt keeps it from being counted twice.").font(.footnote).foregroundStyle(Ink.muted)
                if !suggestions.isEmpty {
                    Button("Apply \(suggestions.count) suggested categories") {
                        var count = 0
                        if store.update({ count = try $0.categorizeSuggestedPurchases(in: interval) }) { result = "\(count) purchases categorized. Balances are unchanged." }
                    }.accessibilityIdentifier("apply-monthly-suggestions")
                    Text("Suggestions use the bank's category and your existing envelopes. Purchases with uncertain receipt matches stay for individual review.").font(.caption)
                }
                if let result { Text(result).font(.footnote).foregroundStyle(Ink.green) }
            }.paperListRows()
            Section(caps: "Purchases") {
                if entries.isEmpty { Text("No posted purchases in this month.") }
                ForEach(entries) { entry in
                    Button { open(entry) } label: {
                        HStack(alignment: .top, spacing: Gap.item) {
                            VStack(alignment: .leading, spacing: Gap.line) {
                                Text(entry.merchant).font(.headline)
                                AssistantBadge(origin: entry.assistantOrigin, edited: entry.assistantLastEdit)
                                Text(entry.date.formatted(.dateTime.day().month(.wide).year())).font(.caption).foregroundStyle(Ink.muted)
                                if let fixed = store.ledger.fixedExpenses(at: entry.date, includeArchived: true).first(where: { $0.id == entry.fixedExpenseID }) { Text("Fixed expense · " + fixed.name).font(.caption).foregroundStyle(Ink.green) }
                                else if let category = store.ledger.categories.first(where: { $0.id == entry.categoryID }) {
                                    Text(entry.expenseID == nil ? "Suggested: " + category.name : category.name).font(.caption).foregroundStyle(Ink.muted)
                                }
                                else { Text("Choose an envelope").font(.caption).foregroundStyle(Ink.warning) }
                            }
                            Spacer(minLength: 8); Text(Money.format(entry.amount)).monospacedDigit(); Image(systemName: "chevron.right").font(.caption)
                        }.foregroundStyle(Ink.green).padding(.vertical, Gap.row)
                    }.accessibilityIdentifier("review-payment-" + entry.id)
                }
            }.paperListRows()
        }.paperForm().paperTitle("Monthly Payments")
            .pullToRefresh(.planning)
            .sheet(item: $bank) { transaction in NavigationStack { ReviewBankPurchase(transaction: transaction) } }
            .sheet(item: $manual) { expense in NavigationStack { ExpenseDetail(expense: expense) } }
    }
    private func transaction(_ entry: SpendingEntry) -> BankTransaction? { store.ledger.reviewableBankPurchases.first { $0.id == entry.bankTransactionID } }
    private func open(_ entry: SpendingEntry) {
        if let expense = store.ledger.expenses.first(where: { $0.id == entry.expenseID }), expense.bankTransactionID != nil || entry.bankTransactionID == nil { manual = expense }
        else if let transaction = transaction(entry) { bank = transaction }
    }
}
