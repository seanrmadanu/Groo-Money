import SwiftUI

struct RecurringList: View {
    @Environment(LedgerStore.self) private var store
    @State private var edit: RecurringBill?
    @State private var suggestion: SubscriptionSuggestion?
    private var suggestions: [SubscriptionSuggestion] { store.ledger.subscriptionSuggestions }
    var body: some View {
        PaperCard {
            AmountRow(label: "Monthly equivalent", amount: store.ledger.activeRecurring.reduce(0) { $0 + $1.monthlyEquivalent })
            PaperDivider()
            AmountRow(label: "Reserved for next 30 days", amount: store.ledger.upcomingReserve())
        }
        NavigationLink { EmailSubscriptionsView() } label: {
            Label("Trials & subscription emails", systemImage: "envelope")
        }
        PaperCard {
            HStack {
                Text("Find recurring payments").font(.headline)
                Spacer()
                Button { Task { await store.refreshBank(force: true) } } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }
                    .disabled(store.bankUpdating).accessibilityLabel("Refresh bank history")
            }
            if store.bankUpdating { ProgressView("Checking bank history…") }
            if let message = store.bankMessage { Text(message).font(.caption).foregroundStyle(Ink.warning) }
            if (store.ledger.bankActivity ?? []).flatMap(\.transactions).isEmpty {
                Text("No bank transactions are available yet. Balances alone cannot reveal subscriptions. You can add a payment manually or use recorded expenses.").font(.subheadline)
            }
            Text("Suggestions need at least two similarly priced weekly, monthly or yearly charges from the same merchant and account. Review each suggestion before adding it.").font(.caption).foregroundStyle(Ink.muted)
            if suggestions.isEmpty { Text("No repeated-payment matches yet.").font(.caption) }
            NavigationLink("Review bank purchases") { BankActivityView() }
            if !(store.ledger.ignoredSubscriptionIDs ?? []).isEmpty {
                Button("Review ignored suggestions again") { _ = store.update { $0.ignoredSubscriptionIDs = [] } }
            }
        }
        if !suggestions.isEmpty {
            SectionHeading(title: "Possible subscriptions", subtitle: "Bank and recorded purchases · review before adding")
            ForEach(suggestions) { candidate in
                Button { suggestion = candidate } label: {
                    HStack(spacing: Gap.item) {
                        MerchantBadge(name: candidate.merchant, logoURL: candidate.logoURL ?? store.merchantLogoURL(for: candidate.merchant))
                        VStack(alignment: .leading, spacing: Gap.line) {
                            Text(candidate.merchant)
                            Text("\(candidate.occurrences) similar charges · \(candidate.cycle.rawValue)\(candidate.occurrences == 2 ? " · Early hint" : "")").font(.caption)
                        }
                        Spacer()
                        Text(Money.format(candidate.amount))
                    }
                }.frame(minHeight: 44)
                Button("Ignore suggestion", role: .destructive) {
                    _ = store.update { ledger in
                        if ledger.ignoredSubscriptionIDs == nil { ledger.ignoredSubscriptionIDs = [] }
                        ledger.ignoredSubscriptionIDs?.append(candidate.id)
                    }
                }.font(.caption)
            }
            Text("Two charges are an early hint, not a confirmed subscription. Regular purchases can look recurring; confirm the merchant and schedule before saving.").font(.footnote)
        }
        if store.ledger.recurring.isEmpty { EmptyNote(symbol: "repeat", title: "No surprises.", message: "Add a recurring payment to see upcoming costs and request a reminder.") }
        ForEach(store.ledger.recurring.sorted { $0.nextDue < $1.nextDue }) { bill in
            Button { edit = bill } label: {
                PaperCard {
                    HStack(spacing: Gap.item) {
                        MerchantBadge(name: bill.name, logoURL: store.merchantLogoURL(for: bill.name))
                        VStack(alignment: .leading, spacing: Gap.line) {
                            HStack {
                                Text(bill.name).font(.headline)
                                AssistantBadge(origin: bill.assistantOrigin, edited: bill.assistantLastEdit)
                            }
                            Text("\(bill.cycle.rawValue) · \(bill.nextDue.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(Ink.muted)
                        }
                        Spacer()
                        Text(bill.renewalAmountUnknown == true ? "Price unknown" : Money.format(bill.amount)).font(.headline)
                    }
                    Text(bill.cancelledAt != nil ? "Cancelled · history retained" : bill.trialEndsAt != nil ? "Trial · renewal estimate" : (bill.source ?? "Manually tracked")).font(.caption).foregroundStyle(Ink.muted)
                    if let mailbox = bill.sourceMailbox { Text(mailbox).font(.caption).foregroundStyle(Ink.muted) }
                    if let charge = store.ledger.possibleChargeAfterCancellation(bill) {
                        Label("Possible charge after cancellation: " + Money.format(charge.amountCents) + " on " + charge.date + ". Review in bank purchases.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Ink.warning)
                    }
                    if bill.cancelledAt == nil {
                        let lead = bill.reminderLeadDays ?? bill.defaultReminderLeadDays
                        Label(bill.remind ? "Reminder requested · \(lead) \(lead == 1 ? "day" : "days") before" : "Reminders off", systemImage: bill.remind ? "bell" : "bell.slash").font(.caption).foregroundStyle(Ink.muted)
                    }
                }
            }.buttonStyle(.plain)
        }
        Text("Active entries reserve estimated cash for planning. Cancelled entries and unknown trial prices are excluded. Bank estimates cannot confirm whether you cancelled with the provider. It becomes an expense only when you choose Mark Paid. Reminders cover the next due date and refresh when you edit or mark a payment paid.").font(.footnote).foregroundStyle(Ink.muted)
            .sheet(item: $edit) { bill in NavigationStack { RecurringForm(existing: bill) } }
            .sheet(item: $suggestion) { candidate in NavigationStack { RecurringForm(suggestion: candidate) } }
    }
}
struct RecurringForm: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var existing: RecurringBill? = nil
    var suggestion: SubscriptionSuggestion? = nil
    var quickDraft: SubscriptionDraft? = nil
    var onSaved: (() -> Void)? = nil
    @State private var name = ""
    @State private var amount = ""
    @State private var category: UUID?
    @State private var due = Date()
    @State private var cycle = BillingCycle.monthly
    @State private var remind = false
    @State private var leadDays = 1
    @State private var isTrial = false
    @State private var dueDateConfirmed = true
    @State private var account: UUID?
    @State private var delete = false
    @State private var cancelled = false
    @State private var initialized = false
    @State private var saving = false
    private var reminderDate: Date? {
        RecurringBill.reminderDate(before: due, leadDays: leadDays)
    }
    private var valid: Bool {
        let validPrice = (Money.cents(amount) ?? 0) > 0 || ((isTrial || existing?.renewalAmountUnknown == true) && amount.isEmpty)
        let validReminder = quickDraft == nil || !remind || (reminderDate ?? .distantPast) > .now
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && validPrice && dueDateConfirmed && validReminder && !saving
    }
    var body: some View {
        PaperForm {
            Section(caps: "Payment") {
                TenderField("Name", text: $name)
                if quickDraft != nil {
                    Toggle("Free trial", isOn: $isTrial)
                        .onChange(of: isTrial) { wasTrial, trial in
                            if leadDays == (wasTrial ? 3 : 1) { leadDays = trial ? 3 : 1 }
                        }
                }
                TenderField(isTrial ? "Renewal price (optional)" : "Amount (USD)", text: $amount, numeric: true)
                Picker("Category", selection: $category) {
                    Text("Uncategorized").tag(UUID?.none)
                    ForEach(store.ledger.categories) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Repeats", selection: $cycle) {
                    ForEach(BillingCycle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                DatePicker(isTrial ? "Trial ends" : quickDraft == nil ? "Next due" : "Next billing date",
                           selection: Binding(get: { due }, set: { due = $0; dueDateConfirmed = true }),
                           displayedComponents: .date)
                if !dueDateConfirmed {
                    Button("Use \(due.formatted(date: .abbreviated, time: .omitted))") { dueDateConfirmed = true }
                }
            }
            Section(caps: "Reminder") {
                Toggle("Remind me before billing", isOn: $remind).disabled(cancelled)
                if remind && !cancelled {
                    Picker("Days before", selection: $leadDays) {
                        ForEach([1, 2, 3, 7, 14, 30], id: \.self) { days in
                            Text("\(days) \(days == 1 ? "day" : "days")").tag(days)
                        }
                    }
                    if dueDateConfirmed, let reminderDate {
                        if reminderDate > .now {
                            LabeledContent("Remind at", value: reminderDate.formatted(date: .abbreviated, time: .shortened))
                        } else if quickDraft != nil {
                            Text("That reminder time has passed. Choose fewer days or turn off the reminder.")
                                .font(.footnote).foregroundStyle(Ink.warning)
                        }
                    }
                    if store.ledger.appPreferences?.remindersEnabled == false {
                        Text("\(AppName.text) reminders are off in Settings.").font(.footnote).foregroundStyle(Ink.warning)
                    }
                    if store.notificationPermission == .denied { NotificationsOffNote() }
                }
            }
            if existing != nil {
                Section {
                    Toggle("Cancelled with provider", isOn: $cancelled)
                    Text("This stops \(AppName.text) reminders and forecasts after saving. It does not cancel the service. Turn off to resume tracking.").font(.caption)
                }
                Section(caps: "Record payment") {
                    Picker("Paid from", selection: $account) { Text("Choose").tag(UUID?.none); ForEach(store.ledger.activeAccounts) { Text($0.name).tag(Optional($0.id)) } }
                    Button("Mark Paid & Advance Due Date") { Task { await save(paid: true) } }.disabled(!valid || account == nil || cancelled || (Money.cents(amount) ?? 0) <= 0)
                    Text("If this payment is already in Activity, do not record it again. Move Next due forward and Save instead. Bank-linked payments do not deduct the saved balance again.").font(.caption)
                }
                Section { Button("Delete Recurring Payment", role: .destructive) { delete = true } }
            }
        }.paperForm().navigationTitle(quickDraft != nil ? "Review Subscription" : existing == nil ? "New Recurring Payment" : "Recurring Payment").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save(paid: false) } }.disabled(!valid) } }
            .onAppear(perform: loadDetails)
            .confirmationDialog("Delete this recurring payment?", isPresented: $delete, titleVisibility: .visible) { Button("Delete", role: .destructive) { if store.update({ if let id = existing?.id { $0.archiveRecurring(id) } }) { Task { await store.refreshReminders() }; dismiss() } } }
    }
    private func loadDetails() {
        guard !initialized else { return }
        initialized = true
        account = store.ledger.activeAccounts.first?.id
        category = store.ledger.categories.last?.id
        if let draft = quickDraft {
            name = draft.name
            amount = draft.amount.map(Money.input) ?? ""
            cycle = draft.cycle ?? .monthly
            isTrial = draft.isTrial
            leadDays = draft.isTrial ? 3 : 1
            remind = true
            dueDateConfirmed = draft.dueDate != nil
            if let date = draft.dueDate { due = date }
            category = nil
        } else if let e = existing {
            name = e.name
            amount = e.renewalAmountUnknown == true ? "" : Money.input(e.amount)
            category = e.categoryID
            due = e.nextDue
            cycle = e.cycle
            remind = e.remind
            isTrial = e.trialEndsAt != nil
            leadDays = e.reminderLeadDays ?? e.defaultReminderLeadDays
            cancelled = e.cancelledAt != nil
        } else if let candidate = suggestion {
            name = candidate.merchant
            amount = Money.input(candidate.amount)
            due = candidate.nextDue
            cycle = candidate.cycle
        }
    }
    private func save(paid: Bool) async {
        guard valid else { return }
        let cents = Money.cents(amount) ?? 0
        saving = true; defer { saving = false }
        let fallbackID = store.ledger.categories.first(where: { $0.name == "Uncategorized" })?.id ?? UUID()
        let category = category ?? fallbackID
        var bill = existing ?? RecurringBill(name: name, amount: cents, categoryID: category, nextDue: due, cycle: cycle, remind: remind)
        bill.name = name; bill.amount = cents; bill.categoryID = category; bill.nextDue = due; bill.cycle = cycle
        bill.remind = remind && !cancelled; bill.renewalAmountUnknown = cents == 0
        bill.cancelledAt = cancelled ? (existing?.cancelledAt ?? Date()) : nil
        if let suggestion { bill.source = "Estimated from purchase history"; bill.bankSuggestionID = suggestion.id }
        if isTrial { bill.trialEndsAt = due }
        if quickDraft != nil || existing?.reminderLeadDays != nil || leadDays != bill.defaultReminderLeadDays {
            bill.reminderLeadDays = leadDays
        }
        if let existing {
            bill.id = existing.id
            let sameSchedule = existing.cycle == cycle && Calendar.current.isDate(existing.nextDue, inSameDayAs: due)
            bill.recurrenceAnchor = sameSchedule ? (existing.recurrenceAnchor ?? existing.nextDue) : due
        } else { bill.recurrenceAnchor = due }
        if bill.remind { _ = await store.enableReminders() }
        if paid { bill.nextDue = bill.advanced(); bill.trialEndsAt = nil }
        let result = store.update { ledger in
            if !ledger.categories.contains(where: { $0.id == category }) {
                ledger.categories.append(BudgetCategory(id: category, name: "Uncategorized", symbol: "tag", limit: 0))
            }
            if paid, let account { try ledger.record(Expense(merchant: name, amount: cents, categoryID: category, accountID: account, note: "Recurring payment"), deductFromBalance: ledger.accounts.first(where: { $0.id == account })?.bankAccountKey == nil) }
            if let i = ledger.recurring.firstIndex(where: { $0.id == bill.id }) { ledger.recurring[i] = bill } else { ledger.recurring.append(bill) }
        }
        if result {
            await store.refreshReminders()
            if let onSaved { onSaved() } else { dismiss() }
        }
    }
}
struct AccountForm: View {
    @Environment(LedgerStore.self) private var store
    private enum AddFlow: String, Identifiable {
        case explanation, manual
        var id: String { rawValue }
    }
    private struct CashEdit: Identifiable {
        var account: Account? = nil
        var id: String { account?.id.uuidString ?? "new-cash-wallet" }
    }
    @State private var addFlow: AddFlow?
    @State private var showPlaid = false
    @State private var cashEdit: CashEdit?
    @State private var pendingPlaid = false
    var body: some View {
        let accounts = store.ledger.activeAccounts
        PaperForm {
            Section { BankSyncStatusView() }.paperListRows()
            if let notice = store.bankImportNotice { Section { Label(notice, systemImage: "checkmark.circle") }.paperListRows() }
            Section(caps: "Your accounts (\(accounts.count))") {
                if !accounts.isEmpty { LabeledContent("Total available", value: Money.format(store.ledger.available)) }
                ForEach(accounts) { account in
                    if account.isCash == true && account.bankAccountKey == nil {
                        HStack(spacing: Gap.item) {
                            NavigationLink { AccountDetailView(accountID: account.id) } label: {
                                AccountRowLabel(name: account.name, detail: "Cash wallet", symbol: "banknote")
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("account-\(account.name)")
                            Button { cashEdit = CashEdit(account: account) } label: {
                                Text(Money.format(account.available)).monospacedDigit().underline()
                                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.borderless)
                                .accessibilityLabel("Edit \(account.name) balance")
                                .accessibilityValue(Money.format(account.available))
                                .accessibilityIdentifier("cash-balance-\(account.name)")
                        }.padding(.vertical, Gap.row)
                    } else {
                        NavigationLink { AccountDetailView(accountID: account.id) } label: {
                            HStack(spacing: Gap.item) {
                                AccountRowLabel(name: account.name, detail: account.bankAccountKey == nil ? "Offline account" : "Connected through Plaid",
                                                symbol: account.bankAccountKey == nil ? "wallet.bifold" : "building.columns")
                                Spacer(minLength: 0)
                                Text(Money.format(account.available)).monospacedDigit()
                            }.padding(.vertical, Gap.row)
                        }.accessibilityIdentifier("account-\(account.name)")
                    }
                }
                Button { showPlaid = true } label: {
                    Label("Import Bank Account via Plaid", systemImage: "building.columns").labelStyle(SettingsIconStyle(tile: 0x2C6A64))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.accessibilityIdentifier("import-bank-plaid")
                Button { addFlow = .explanation } label: {
                    Label("Add Offline Account", systemImage: "square.and.pencil").labelStyle(SettingsIconStyle(tile: 0x6B7336))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.accessibilityIdentifier("add-info-manually")
                if !accounts.contains(where: { $0.isCash == true }) {
                    Button { cashEdit = CashEdit() } label: {
                        Label("Add Cash", systemImage: "banknote").labelStyle(SettingsIconStyle(tile: 0x3F7A4E))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.accessibilityIdentifier("add-cash")
                }
            }.paperListRows()
            if store.ledger.accounts.contains(where: { $0.isArchived == true }) {
                Section(caps: "Removed cards · history retained") {
                    ForEach(store.ledger.accounts.filter { $0.isArchived == true }) { account in
                        HStack {
                            NavigationLink(account.name) { AccountDetailView(accountID: account.id) }
                            Button("Restore") { _ = store.update { try $0.restoreCardAndHistory(account.id) } }.buttonStyle(.borderless)
                        }
                    }
                    Text("Restored cards use their saved ledger balance. Review the balance before recording purchases.").font(.caption)
                }.paperListRows()
            }
        }.paperForm().paperTitle("Accounts")
            .pullToRefresh(.accounts)
            .sheet(isPresented: $showPlaid) { NavigationStack { BankConnectionView() } }
            .sheet(item: $cashEdit) { edit in NavigationStack { CashBalanceEditor(account: edit.account) } }
            .sheet(item: $addFlow, onDismiss: {
                if pendingPlaid { pendingPlaid = false; showPlaid = true }
            }) { flow in
                NavigationStack {
                    if flow == .manual { ManualAccountForm() }
                    else {
                        ManualAccountExplanation(
                            goBack: { addFlow = nil },
                            continueManually: { addFlow = .manual },
                            connectPlaid: { pendingPlaid = true; addFlow = nil }
                        )
                    }
                }.presentationDetents(flow == .explanation ? [.medium, .large] : [.large])
                    .presentationDragIndicator(.hidden)
            }
    }
}

private struct CashBalanceEditor: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var amount: String
    @State private var saveError: String?
    let account: Account?

    init(account: Account?) {
        self.account = account
        _amount = State(initialValue: account.map { Money.input($0.available) } ?? "")
    }

    var body: some View {
        PaperForm {
            TenderField("Cash on hand (USD)", text: $amount, numeric: true, autofocus: true)
                .accessibilityIdentifier("cash-on-hand")
        }.paperForm().navigationTitle(account?.name ?? "Add Cash").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(Money.cents(amount) == nil)
                        .accessibilityIdentifier("save-cash")
                }
            }
            .alert("Cash couldn’t be saved", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "") }
    }

    private func save() {
        guard let cents = Money.cents(amount) else { return }
        if store.update({ ledger in
            if let account {
                guard let current = ledger.activeAccounts.first(where: { $0.id == account.id }),
                      current.isCash == true, current.bankAccountKey == nil,
                      current.available == account.available, current.balanceRevision == account.balanceRevision else { throw LedgerError.staleEdit }
                if cents != current.available { ledger.setBalance(accountID: current.id, available: cents) }
            } else {
                guard !ledger.activeAccounts.contains(where: { $0.isCash == true }) else { throw LedgerError.staleEdit }
                ledger.accounts.append(Account(name: "Cash", available: cents, isCash: true))
            }
        }) {
            dismiss()
        } else {
            saveError = store.error
            store.error = nil
        }
    }
}

private struct ManualAccountExplanation: View {
    let goBack: () -> Void
    let continueManually: () -> Void
    let connectPlaid: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("An offline account is a local record for tracking money yourself. It does not connect to a bank or sync balances or transactions, even if you enter a real bank name or balance. You’re responsible for updating purchases and balances. For automatic updates, choose Import Bank Account via Plaid.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Continue", action: continueManually).buttonStyle(PrimaryButton())
                    .accessibilityIdentifier("continue-manual-account")
                Button(action: connectPlaid) {
                    Text("Add Account via Plaid").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.bordered)
                    .accessibilityIdentifier("explanation-connect-plaid")
                Button(action: goBack) { Text("Go Back").frame(maxWidth: .infinity, minHeight: 44) }
            }.padding(24).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
        }.paperForm().navigationTitle("Add Offline Account").navigationBarTitleDisplayMode(.inline)
    }
}

struct ManualAccountForm: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var existing: Account? = nil
    @State private var name = ""
    @State private var amount = ""
    @State private var cash = false
    var body: some View {
        PaperForm {
            Section {
                TenderField("Account name", text: $name)
                if existing?.bankAccountKey == nil { Toggle("Cash wallet", isOn: $cash) }
                TenderField("Available balance (USD)", text: $amount, numeric: true)
            } header: { Text(existing == nil ? "Your account" : "Update recorded balance") } footer: { Text("A nickname and balance are enough. No banking details are collected. Enter 0 if you want to start tracking purchases without an opening balance.") }
            Section { Text("New purchases deduct from this balance. Updating the balance replaces the current amount and keeps your purchase history. For an older purchase already included in the balance, turn off Deduct from current balance.").font(.footnote).foregroundStyle(Ink.muted) }
        }.paperForm().navigationTitle(existing == nil ? "Offline Account" : "Update Balance").navigationBarTitleDisplayMode(.inline)
            .bottomAdd(existing == nil ? "Add Account" : "Save", identifier: "save-manual-account") { save() }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { if let existing { name = existing.name; amount = Money.input(max(0, existing.available)); cash = existing.isCash == true } }
    }
    private func save() {
        guard let cents = Money.cents(amount), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { store.error = "Enter an account name and a valid balance."; return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if store.update({ ledger in
            if let existing, let i = ledger.accounts.firstIndex(where: { $0.id == existing.id }) {
                ledger.accounts[i].name = trimmedName
                if existing.bankAccountKey == nil { ledger.accounts[i].isCash = cash }
                ledger.setBalance(accountID: existing.id, available: cents)
                ledger.accounts[i].source = "Manual"
            } else { ledger.accounts.append(Account(name: trimmedName, available: cents, isCash: cash)) }
        }) { dismiss() }
    }
}

struct AccountDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var deletingCard = false
    @Environment(LedgerStore.self) private var store
    let accountID: UUID
    @State private var addPurchase = false
    @State private var selectedExpense: Expense?
    private var account: Account? { store.ledger.accounts.first { $0.id == accountID } }
    private var purchases: [Expense] { store.ledger.expenses.filter { $0.accountID == accountID }.sorted { $0.date > $1.date } }
    var body: some View {
        PaperForm {
            if let account {
                Section {
                    LabeledContent("Available balance", value: Money.format(account.available))
                    Text(account.bankAccountKey == nil ? "Manual account · no bank connection" : "Connected through Plaid · updates automatically").font(.caption).foregroundStyle(Ink.muted)
                    Text("Updated \(account.updated.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(Ink.muted)
                }.paperListRows()
                if account.isArchived != true && account.bankAccountKey == nil { Section {
                    NavigationLink("Update Balance") { ManualAccountForm(existing: account) }
                } }
                if account.isArchived != true {
                    Section {
                        NavigationLink { CardArtworkPicker(accountID: account.id) } label: {
                            LabeledContent("Card design", value: CardArtworkPicker.designName(for: account, catalog: CardArtworkLibrary.catalog))
                        }.accessibilityIdentifier("choose-card-design")
                    }
                }
                if account.bankAccountKey != nil {
                    Section {
                        BankSyncStatusView()
                        if let details = account.bankDetails {
                            if let bank = details.institutionName { LabeledContent("Bank", value: bank) }
                            if let mask = details.mask { LabeledContent("Ending in", value: mask) }
                            if let balance = details.currentBalance { LabeledContent("Current balance", value: Money.format(balance)) }
                        }
                        Text("Balances and bank activity update automatically. Your bank may take time to post new purchases.").font(.footnote).foregroundStyle(Ink.muted)
                    }.paperListRows()
                }
                Section(caps: "Purchases (\(purchases.count))") {
                    if purchases.isEmpty { Text("Your purchases for this account will appear here.").foregroundStyle(Ink.muted) }
                    ForEach(purchases) { expense in
                        Button { selectedExpense = expense } label: { ExpenseListRow(expense: expense) }.buttonStyle(.plain)
                    }
                }.paperListRows()
                if account.isArchived != true {
                    Section {
                        Button("Delete Card", systemImage: "trash", role: .destructive) { deletingCard = true }
                            .accessibilityIdentifier("delete-card")
                    } footer: { Text("Move this card and its related transactions, expenses, receipts and notes to Settings → Archive.") }
                }

            }
        }.paperForm().navigationTitle(account?.name ?? "Account").navigationBarTitleDisplayMode(.inline)
            .pullToRefresh(.accounts)
            .confirmationDialog("Delete this card and archive its information?", isPresented: $deletingCard, titleVisibility: .visible) {
                Button("Delete Card", role: .destructive) {
                    if store.update({ $0.archiveCardAndHistory(accountID) }) { Task { await store.refreshReminders() }; dismiss() }
                }.accessibilityIdentifier("confirm-delete-card")
                Button("Cancel", role: .cancel) {}
            } message: { Text("You can restore the card and its history together from Settings → Archive.") }
            .bottomAdd("Add Purchase", enabled: account != nil && account?.isArchived != true) { addPurchase = true }
            .sheet(isPresented: $addPurchase) { NavigationStack { ExpenseForm(initialAccount: accountID) } }
            .sheet(item: $selectedExpense) { expense in NavigationStack { ExpenseDetail(expense: expense) } }
    }
}

struct SubscriptionsView: View {
    @State private var adding = false
    var body: some View {
        PaperScreen { RecurringList() }.paperTitle("Subscriptions").pullToRefresh(.planning)
            .bottomAdd("Add subscription") { adding = true }
            .sheet(isPresented: $adding) { NavigationStack { RecurringForm() } }
    }
}

struct PossibleSubscriptionsView: View {
    @Environment(LedgerStore.self) private var store
    var accountID: UUID?
    private var account: Account? { store.ledger.accounts.first { $0.id == accountID } }
    var body: some View {
        List {
            Section {
                if let account { Label(account.name, systemImage: "creditcard") }
                Text("Repeated charges can suggest a subscription. Review these estimates before treating them as confirmed payments.").font(.footnote)
            }
            let suggestions = store.ledger.possibleSubscriptions(for: account)
            if suggestions.isEmpty { Text("No possible subscriptions found yet.") }
            ForEach(suggestions) { suggestion in
                HStack(spacing: Gap.item) {
                    MerchantBadge(name: suggestion.merchant, logoURL: suggestion.logoURL ?? store.merchantLogoURL(for: suggestion.merchant))
                    VStack(alignment: .leading, spacing: Gap.line) {
                        Text(suggestion.merchant)
                        Text("\(suggestion.cycle.rawValue) · \(suggestion.occurrences) similar charges").font(.caption).foregroundStyle(Ink.muted)
                    }
                    Spacer(); Text(Money.format(suggestion.amount))
                }
            }
        }.paperForm().navigationTitle("Possible subscriptions")
            .pullToRefresh(.accounts)
    }
}

private struct AccountRowLabel: View {
    let name, detail, symbol: String
    @ScaledMetric(relativeTo: .body) private var size = 36.0
    var body: some View {
        HStack(spacing: Gap.item) {
            Image(systemName: symbol).font(.system(size: size * 0.42)).foregroundStyle(Ink.action)
                .frame(width: size, height: size).background(Ink.periodControl, in: RoundedRectangle(cornerRadius: size * 0.28)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Gap.line) { Text(name); Text(detail).font(.caption).foregroundStyle(Ink.muted) }
        }
    }
}
