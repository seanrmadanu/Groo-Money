import SwiftUI
import PhotosUI

struct BudgetView: View {
    var onEditing: (Bool) -> Void = { _ in }
    @Environment(LedgerStore.self) private var store
    @State private var editing: BudgetCategory?
    @State private var adding = false
    @State private var selecting = false
    @State private var selected = Set<UUID>()
    @State private var deleting = false
    @State private var editingAllocations = false
    @State private var showingFunding = false
    @State private var addingFixed = false
    @State private var editingFixed: FixedExpense?
    @State private var selectedMonth: Date?
    @State private var managingFixed = false
    @State private var selectedFixed = Set<UUID>()
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.settingsShortcut) private var settingsShortcut

    var body: some View {
        let now = Date()
        let currentMonth = store.ledger.month(at: now, calendar: MonthlyBudgetPlan.calendar).start
        let month = selectedMonth ?? currentMonth
        let interval = store.ledger.month(at: month, calendar: MonthlyBudgetPlan.calendar)
        let plan = store.ledger.budgetPlan(at: month, now: now)
        let fixedExpenses = store.ledger.fixedExpenses(at: month).sorted {
            $0.amount == $1.amount ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.amount > $1.amount
        }
        let fundingLimit = store.ledger.budgetPlanFundingLimit(for: month, now: now)
        let assigned = store.ledger.allocatedToEnvelopes(in: plan)
        let spending = SpendingSummary(entries: store.ledger.spendingEntries(in: interval))
        BudgetOverviewScreen {
            BudgetMonthHeader(month: month, currentMonth: currentMonth) { selectMonth($0, currentMonth: currentMonth) }
        } content: {
            allocationDetails(plan, assigned: assigned, spending: spending, interval: interval, fundingLimit: fundingLimit)
            if showingFunding {
                PaperCard { BudgetFundingSummary(showBudgetCapacity: month == currentMonth) }
            }
            PaperCard {
                HStack {
                    let paid = fixedExpenses.filter { store.ledger.fixedOutstanding($0, at: month) == 0 }.count
                    VStack(alignment: .leading, spacing: Gap.line) {
                        Text("Fixed expenses").font(.headline)
                        Text("\(paid) of \(fixedExpenses.count) paid").font(.subheadline).foregroundStyle(Ink.muted)
                    }
                    Spacer()
                    if !managingFixed && !fixedExpenses.isEmpty {
                        ToneRing(fraction: Double(paid) / Double(fixedExpenses.count), color: Color(fixed: 0x7F9A6B), line: 4) { }
                            .frame(width: 34, height: 34).padding(.trailing, 6).accessibilityHidden(true)
                    }
                    if managingFixed {
                        Button("Paid", systemImage: "checkmark") {
                            if store.update({ ledger in
                                for id in selectedFixed { try ledger.setFixedExpensePaid(id, paid: true, in: month) }
                            }) { selectedFixed.removeAll() }
                        }.disabled(selectedFixed.isEmpty)
                        Button("Add", systemImage: "plus") { addingFixed = true }
                            .accessibilityIdentifier("add-fixed-expense")
                        Button("Done") { managingFixed = false; selectedFixed.removeAll() }
                    } else {
                        Button { managingFixed = true } label: { Text("Edit").frame(minHeight: 44).contentShape(Rectangle()) }
                            .foregroundStyle(Ink.accent)
                            .accessibilityIdentifier("edit-fixed-expenses")
                    }
                }
                if fixedExpenses.isEmpty {
                    Text("No fixed expenses planned for this month.").font(.subheadline).foregroundStyle(Ink.muted)
                }
                PaperRows(items: fixedExpenses) { fixed in
                    fixedExpenseRow(fixed, month: month, canPay: month <= currentMonth)
                }
            }
            if month <= currentMonth {
                NavigationLink { MonthlyPaymentsReview(initialMonth: month) } label: { Label("Review monthly payments", systemImage: "list.bullet.rectangle").frame(minHeight: 44) }.accessibilityIdentifier("review-monthly-payments")
            }
            ForEach(store.ledger.categories) { category in
                if selecting {
                    Button {
                        if selected.contains(category.id) { selected.remove(category.id) } else { selected.insert(category.id) }
                    } label: { categoryCard(category, plan: plan, spent: spending.categories[category.id] ?? 0) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("budget-select-" + category.id.uuidString)
                        .accessibilityAddTraits(selected.contains(category.id) ? .isSelected : [])
                        .popover(isPresented: Binding(get: { deleting && store.ledger.categories.first(where: { selected.contains($0.id) })?.id == category.id }, set: { deleting = $0 }), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 16) {
                                Text(selected.count == 1 ? "Delete \(category.name)?" : "Delete \(selected.count) envelopes?").font(.headline)
                                Text("You can restore these envelopes from Settings → Archive. Their purchases stay in Uncategorized until restored.").font(.subheadline)
                                HStack(spacing: 16) {
                                    Button("Cancel") { deleting = false }
                                        .frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.bordered)
                                    Button(role: .destructive) {
                                        if store.update({ $0.archiveCategories(selected) }) { deleting = false; selected.removeAll(); selecting = false }
                                    } label: {
                                        Text("Delete").foregroundStyle(.white).lineLimit(1).frame(maxWidth: .infinity, minHeight: 44)
                                    }.buttonStyle(.borderedProminent).tint(Ink.destructive)
                                        .accessibilityIdentifier("confirm-delete-envelopes")
                                }
                            }.padding(20).frame(idealWidth: 300).presentationCompactAdaptation(.popover)
                        }
                } else {
                    NavigationLink {
                        CategoryReviewView(scope: .envelope(category.id), interval: interval)
                    } label: { categoryCard(category, plan: plan, spent: spending.categories[category.id] ?? 0) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Review \(category.name) expenses and bills")
                }
            }
            Text("Allocations apply to the selected month. Unspent amounts don’t roll over.").font(.footnote).foregroundStyle(Ink.muted)
        }.paperTitle("Budgets")
            .onChange(of: selecting) { _, value in onEditing(value) }
            .pullToRefresh(.planning)
            .paperPeriodSwipe { offset in
                if let date = MonthlyBudgetPlan.calendar.date(byAdding: .month, value: offset, to: month) {
                    selectMonth(date, currentMonth: currentMonth)
                }
            }
            .toolbar {
                if !selecting { SettingsToolbarButton(shortcut: settingsShortcut) }
                if #available(iOS 26, *) {
                    ToolbarItem(placement: .topBarTrailing) { editButton }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) { editButton }
                }
                if !selecting { AddToolbarButton(name: "Add category") { adding = true } }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    VStack(alignment: .leading, spacing: Gap.item) {
                        Text("\(selected.count) selected").font(.subheadline).foregroundStyle(Ink.muted)
                        HStack(spacing: Gap.item) {
                            Button {
                                editing = store.ledger.categories.first { selected.contains($0.id) }
                            } label: {
                                Label("Edit", systemImage: "pencil").lineLimit(1).frame(maxWidth: .infinity, minHeight: 44)
                            }.buttonStyle(.bordered).disabled(selected.count != 1)
                            Button(role: .destructive) { deleting = true } label: {
                                Label("Delete", systemImage: "trash").lineLimit(1).frame(maxWidth: .infinity, minHeight: 44)
                            }.buttonStyle(.bordered).tint(Ink.danger).disabled(selected.isEmpty)
                        }
                    }.padding(Gap.card)
                        .background(Ink.card, in: RoundedRectangle(cornerRadius: Round.card))
                        .overlay(RoundedRectangle(cornerRadius: Round.card).stroke(Ink.line, lineWidth: 1))
                        .padding(.horizontal).padding(.bottom, 8)
                }
            }
            .sheet(item: $editing) { category in NavigationStack { CategoryForm(category: category, month: month) } }
            .sheet(isPresented: $adding) { NavigationStack { CategoryForm(category: nil, month: month) } }
            .sheet(isPresented: $editingAllocations) { NavigationStack { MonthlyAllocationsForm(month: month) } }
            .sheet(isPresented: $addingFixed) { NavigationStack { FixedExpenseForm(month: month) } }
            .sheet(item: $editingFixed) { fixed in NavigationStack { FixedExpenseForm(existing: fixed, month: month) } }
    }

    private func fixedExpenseRow(_ fixed: FixedExpense, month: Date, canPay: Bool) -> some View {
        let paid = store.ledger.fixedOutstanding(fixed, at: month) == 0
        let account = store.ledger.activeAccounts.first { $0.id == fixed.paymentAccountID }
        return HStack(spacing: Gap.item) {
            if managingFixed {
                Button {
                    if !selectedFixed.insert(fixed.id).inserted { selectedFixed.remove(fixed.id) }
                } label: {
                    Image(systemName: selectedFixed.contains(fixed.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3).frame(width: 44, height: 44)
                }.buttonStyle(.plain).disabled(!canPay || paid)
                    .accessibilityLabel("Select \(fixed.name)")
                    .accessibilityAddTraits(selectedFixed.contains(fixed.id) ? .isSelected : [])
            }
            Button { editingFixed = fixed } label: {
                HStack(spacing: Gap.item) {
                    if !managingFixed {
                        Image(systemName: paid ? "checkmark.circle" : "circle").font(.title3)
                            .foregroundStyle(paid ? Ink.accent : Ink.muted).frame(width: 30, alignment: .leading)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: Gap.line) {
                        HStack { Text(fixed.name); AssistantBadge(origin: fixed.assistantOrigin, edited: fixed.assistantLastEdit) }
                        if let account { Text("Pay using \(account.name)").font(.caption).foregroundStyle(Ink.muted) }
                        let recorded = store.ledger.fixedPaid(fixed, at: month)
                        if recorded > 0 && !paid {
                            Text("\(Money.format(recorded)) paid").font(.caption).foregroundStyle(Ink.muted)
                        }
                        let pending = store.ledger.fixedPending(fixed, at: month)
                        if pending > 0 { Text("\(Money.format(pending)) pending").font(.caption).foregroundStyle(Ink.muted) }
                    }
                    Spacer()
                    Text(Money.format(fixed.amount)).monospacedDigit()
                    if paid { Text("Paid").font(.caption.weight(.semibold)).foregroundStyle(Ink.accent) }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Ink.muted)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(.vertical, Gap.row)
    }

    private func selectMonth(_ date: Date, currentMonth: Date) {
        selectedMonth = date == currentMonth ? nil : date
        selected.removeAll()
        managingFixed = false
        selectedFixed.removeAll()
        deleting = false
    }

    private var editButton: some View {
        Button(selecting ? "Done" : "Edit") {
            selecting.toggle()
            selected.removeAll()
        }.font(.body).foregroundStyle(Ink.heading).buttonStyle(.plain).frame(minHeight: 44)
    }

    private func statistic(_ title: String, _ amount: Int64, symbol: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Gap.line) {
            HStack(spacing: 4) {
                Text(title)
                if let symbol { Image(systemName: symbol).font(.caption2).accessibilityHidden(true) }
            }.font(.caption.weight(.medium)).foregroundStyle(Tone.soft)
            Text(Money.format(amount)).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Tone.ink)
        }.lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, Gap.item).padding(.vertical, Gap.small)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(Tone.inset, in: RoundedRectangle(cornerRadius: Round.inner)).contentShape(Rectangle())
    }

    private func allocationDetails(_ plan: MonthlyBudgetPlan, assigned: Int64, spending: SpendingSummary, interval: DateInterval, fundingLimit: Int64?) -> some View {
        let unallocated = plan.total - assigned
        let remaining = plan.total - spending.envelopeTotal
        let ratio = plan.total > 0 ? Double(spending.envelopeTotal) / Double(plan.total) : 0
        let largeText = textSize.isAccessibilitySize
        let top = largeText ? AnyLayout(VStackLayout(alignment: .leading, spacing: Gap.item)) : AnyLayout(HStackLayout(spacing: Gap.item))
        let stats = largeText ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: Gap.item) {
            top {
                VStack(alignment: .leading, spacing: Gap.line) {
                    Text(Calendar.current.isDate(interval.start, equalTo: Date(), toGranularity: .month) ? "Spent this month" : "Spent in envelopes")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Tone.soft)
                    MoneyText(amount: spending.envelopeTotal).font(.largeTitle.bold()).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.5)
                    HStack(spacing: 5) {
                        if remaining < 0 { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                        Text(remaining < 0 ? "Over budget by \(Money.format(abs(remaining)))" : "\(Money.format(remaining)) remaining").monospacedDigit()
                    }.font(.subheadline.weight(remaining < 0 ? .semibold : .medium)).foregroundStyle(Tone.soft)
                        .accessibilityElement(children: .combine).accessibilityIdentifier("monthly-budget-remaining")
                }.frame(maxWidth: .infinity, alignment: .leading)
                ToneRing(fraction: ratio, line: 9) {
                    VStack(spacing: 0) {
                        Text(plan.total > 0 ? ratio.formatted(.percent.precision(.fractionLength(0))) : "—").font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                        Text("used").font(.caption2.weight(.medium)).foregroundStyle(Tone.soft)
                    }.padding(12).dynamicTypeSize(...DynamicTypeSize.xLarge)
                }.frame(width: 84, height: 84).accessibilityElement(children: .combine)
            }
            stats {
                Button { editingAllocations = true } label: {
                    statistic("Budget", plan.total, symbol: "pencil")
                }.accessibilityIdentifier("edit-monthly-allocations")
                Button { editingAllocations = true } label: {
                    statistic(unallocated < 0 ? "Overallocated" : "Unallocated", abs(unallocated), symbol: unallocated < 0 ? "exclamationmark.triangle" : nil)
                }.accessibilityIdentifier("monthly-unallocated")
                Button { showingFunding.toggle() } label: {
                    statistic("Free cash", store.ledger.budgetCapacity())
                }.accessibilityHint("Show or hide current account balances and unpaid bills")
            }.buttonStyle(.plain)
            if spending.unassigned > 0 {
                NavigationLink {
                    CategoryReviewView(scope: .unassigned, interval: interval)
                } label: {
                    HStack(spacing: Gap.small) {
                        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                        Text("\(Money.format(spending.unassigned)) needs an envelope").monospacedDigit()
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }.font(.subheadline.weight(.semibold)).padding(.horizontal, Gap.item).padding(.vertical, Gap.small).frame(minHeight: 44)
                        .background(Tone.inset, in: RoundedRectangle(cornerRadius: Round.inner)).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if showingFunding || selecting {
                HStack { Text("Allocated").foregroundStyle(Tone.soft); Spacer(); MoneyText(amount: assigned).fontWeight(.semibold) }
                    .font(.subheadline).accessibilityElement(children: .combine).accessibilityIdentifier("monthly-envelope-total")
            }
            if let fundingLimit, plan.total > fundingLimit || assigned > fundingLimit {
                Label("Your saved plan exceeds the funds currently available. Edit allocations to bring it within the available balance.", systemImage: "exclamationmark.triangle").font(.footnote)
            }
        }.foregroundStyle(Tone.ink).padding(Gap.card).frame(maxWidth: .infinity, alignment: .leading).toneCard(Tone.budget)
    }

    private func categoryCard(_ category: BudgetCategory, plan: MonthlyBudgetPlan, spent: Int64) -> some View {
        let limit = plan.allocation(for: category.id)
        let remaining = limit - spent
        return PaperCard {
            HStack(spacing: 12) {
                CategoryIcon(symbol: category.symbol, tinted: true)
                Text(category.name).font(.title3.weight(.semibold))
                AssistantBadge(origin: nil, edited: category.assistantLastEdit)
                Spacer()
                Image(systemName: selecting ? (selected.contains(category.id) ? "checkmark.circle.fill" : "circle") : "receipt")
                    .font(.title3).frame(minWidth: 44, minHeight: 44)
            }
            AmountRow(label: remaining < 0 ? "Over budget by" : "Remaining", amount: abs(remaining), warning: remaining < 0)
            BudgetMeter(spent: spent, limit: limit)
            Text("\(Money.format(spent)) spent / \(Money.format(limit)) allocated")
                .font(.caption).foregroundStyle(Ink.muted)
        }
    }

}

private struct BudgetOverviewScreen<Header: View, Content: View>: View {
    @Environment(\.floatingDockHeight) private var dockHeight
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header.padding(.leading, 16).padding(.trailing, 4)
                VStack(alignment: .leading, spacing: 20) { content }.padding(.horizontal, 16)
            }.padding(.top, 16).padding(.bottom, dockHeight + 28)
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
        }.scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
            .background { PaperBackground() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .foregroundStyle(Ink.heading).tint(Ink.heading)
            .onAppear { TenderTrace.point(.screen) }
    }
}

private struct BudgetMonthHeader: View {
    let month: Date
    let currentMonth: Date
    let select: (Date) -> Void

    private var lastMonth: Date { shifted(currentMonth, by: -1) }
    private var nextMonth: Date { shifted(currentMonth, by: 1) }
    private var relativeTitle: String {
        CalendarPeriod.month.label(for: month, relativeTo: currentMonth, calendar: MonthlyBudgetPlan.calendar)
    }

    var body: some View {
        PaperPeriodHeader {
            PaperMonthTitle(month: month, calendar: MonthlyBudgetPlan.calendar)
                .accessibilityIdentifier("budget-month-title")
        } controls: {
            controls
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            PaperPeriodArrow(symbol: "chevron.backward", label: "Previous budget month") { select(shifted(month, by: -1)) }
                .accessibilityIdentifier("budget-previous-month")
            Menu {
                Button("Last month") { select(lastMonth) }
                Button("This month") { select(currentMonth) }
                Button("Next month") { select(nextMonth) }
            } label: {
                PaperPeriodPill(title: relativeTitle)
            }.menuIndicator(.hidden)
                .accessibilityHint("Jump to the previous, current or next calendar month.")
                .accessibilityIdentifier("budget-month-menu")
            PaperPeriodArrow(symbol: "chevron.forward", label: "Next budget month") { select(shifted(month, by: 1)) }
                .accessibilityIdentifier("budget-next-month")
        }.buttonStyle(.plain)
    }

    private func shifted(_ date: Date, by offset: Int) -> Date {
        MonthlyBudgetPlan.calendar.date(byAdding: .month, value: offset, to: date) ?? date
    }
}

struct MonthlyAllocationsForm: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let month: Date
    @State private var drafts: [UUID: String] = [:]
    @State private var totalDraft: String?
    @State private var saveError: String?
    private var plan: MonthlyBudgetPlan { store.ledger.budgetPlan(at: month) }
    private var fundingLimit: Int64? { store.ledger.budgetPlanFundingLimit(for: month) }

    private func input(for category: BudgetCategory, plan: MonthlyBudgetPlan) -> String {
        let amount = plan.allocation(for: category.id)
        return drafts[category.id] ?? (amount == 0 ? "" : Money.input(amount))
    }
    private var allocations: [UUID: Int64]? {
        let plan = plan
        var result: [UUID: Int64] = [:]
        for category in store.ledger.categories {
            let text = input(for: category, plan: plan)
            guard let amount = text.isEmpty ? 0 : Money.cents(text) else { return nil }
            result[category.id] = amount
        }
        return result
    }
    private var totalInput: String { totalDraft ?? (plan.total == 0 ? "" : Money.input(plan.total)) }
    private var total: Int64? {
        // Preserve large legacy totals when only envelope amounts are being edited.
        if totalDraft == nil { return plan.total }
        return totalInput.isEmpty ? 0 : Money.cents(totalInput)
    }
    private var canSave: Bool {
        guard let total, let allocations else { return false }
        return total <= (fundingLimit ?? total) && allocations.values.reduce(0, +) <= total
    }
    var body: some View {
        PaperForm {
            if let fundingLimit {
                Section { BudgetFundingSummary(); Button("Use available amount") { totalDraft = Money.input(fundingLimit) } }
            }
            Section {
                TenderField("Total monthly allocation (USD)", text: Binding(get: { totalInput }, set: { totalDraft = $0 }), numeric: true).accessibilityIdentifier("monthly-budget-input")
                if let total, let allocations {
                    let assigned = allocations.values.reduce(0, +)
                    AmountRow(label: "Total monthly allocation", amount: total)
                        .accessibilityIdentifier("allocation-draft-total")
                    AmountRow(label: "Allocated to envelopes", amount: assigned)
                        .accessibilityIdentifier("allocation-draft-assigned")
                    AmountRow(label: assigned > total ? "Overallocated by" : "Available to allocate", amount: abs(total - assigned), warning: assigned > total)
                        .accessibilityIdentifier("allocation-draft-unallocated")
                    if assigned > total {
                        Text("Your envelopes exceed the monthly total. Reduce an envelope amount or increase your monthly allocation.")
                            .font(.footnote).foregroundStyle(Ink.warning)
                    }
                    if let fundingLimit, total > fundingLimit { Text("The maximum allocation is \(Money.format(fundingLimit)) after fixed expenses.").foregroundStyle(Ink.warning).font(.footnote).accessibilityIdentifier("allocation-cap-warning") }
                } else {
                    Text("Enter valid amounts for your monthly total and envelopes.").foregroundStyle(Ink.warning)
                }
            } header: { Text(month, format: Date.FormatStyle(calendar: MonthlyBudgetPlan.calendar).month(.wide).year()) }
            footer: { Text("Set the amount available for envelopes after fixed expenses for this month.") }
            Section {
                ForEach(store.ledger.categories) { category in
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) {
                            Label(category.name, systemImage: category.symbol)
                            Spacer(minLength: 0)
                            amountField(category).frame(width: 120)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Label(category.name, systemImage: category.symbol)
                            amountField(category)
                        }
                    }
                }
            } header: { SectionTitle("Monthly allocations · USD") }
            footer: { Text("Allocations are spending limits. Changing them doesn’t move money or alter your purchases.") }
        }.paperForm().navigationTitle("Monthly allocations").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let allocations, let total else { return }
                        if store.update({ try $0.setMonthlyAllocations(allocations, total: total, for: month) }) { dismiss() }
                        else { saveError = store.error; store.error = nil }
                    }.disabled(!canSave).accessibilityIdentifier("save-monthly-allocations")
                }
            }
            .alert("Allocations couldn’t be saved", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "") }
    }
    private func amountField(_ category: BudgetCategory) -> some View {
        TenderField("0.00", text: Binding(get: { input(for: category, plan: plan) }, set: { drafts[category.id] = $0 }), numeric: true).multilineTextAlignment(.trailing).frame(minHeight: 44)
            .accessibilityLabel(category.name + " monthly allocation in US dollars")
            .accessibilityIdentifier("monthly-allocation-" + category.id.uuidString)
    }
}
struct CategoryForm: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let category: BudgetCategory?
    let month: Date
    @State private var name = ""
    @State private var amount = ""
    @State private var symbol = "tag"
    private let symbols = ["tag", "carrot", "cup.and.saucer", "bag", "tram", "house", "heart", "airplane", "graduationcap", "gift"]
    private var plan: MonthlyBudgetPlan { store.ledger.budgetPlan(at: month) }
    private var fundingLimit: Int64? { store.ledger.budgetPlanFundingLimit(for: month) }
    private var canSave: Bool {
        let total = plan.total
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Money.cents(amount) != nil && proposedTotal <= min(total, fundingLimit ?? total)
    }
    private var proposedTotal: Int64 {
        store.ledger.allocatedToEnvelopes(in: plan) - (category.map { plan.allocation(for: $0.id) } ?? 0) + (Money.cents(amount) ?? 0)
    }
    var body: some View {
        PaperForm {
            if fundingLimit != nil { Section { BudgetFundingSummary() } }
            Section(caps: "Envelope") { TenderField("Category name", text: $name); TenderField("Monthly allocation (USD)", text: $amount, numeric: true); Picker("Icon", selection: $symbol) { ForEach(symbols, id: \.self) { Label($0, systemImage: $0).tag($0) } } }
            Section {
                AmountRow(label: "Monthly budget", amount: plan.total)
                AmountRow(label: proposedTotal > plan.total ? "Overallocated by" : "Available to allocate",
                          amount: abs(plan.total - proposedTotal), warning: proposedTotal > plan.total)
            } header: { Text(month, format: Date.FormatStyle(calendar: MonthlyBudgetPlan.calendar).month(.wide).year()) }
            footer: { Text("The amount applies to this month. Category names and icons are shared across months.") }
            Section { Text("An allocation is a spending limit, not a transfer or an expense.").foregroundStyle(Ink.muted) }
        }.paperForm().navigationTitle(category == nil ? "New Category" : "Edit Category").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!canSave) }
            }
            .onAppear { if let category { name = category.name; amount = Money.input(plan.allocation(for: category.id)); symbol = category.symbol } }
    }
    private func save() {
        guard let cents = Money.cents(amount) else { return }
        if store.update({ ledger in
            if let category, !ledger.categories.contains(where: { $0.id == category.id }) { throw LedgerError.staleEdit }
            var updated = category ?? BudgetCategory(name: name, symbol: symbol, limit: cents)
            updated.name = name; updated.symbol = symbol; updated.limit = cents
            try ledger.setCategoryAllocation(updated, for: month)
        }) { dismiss() }
    }
}
struct ShoppingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var categoryID: UUID?
    @State private var record = false
    @State private var quantity = 1
    @State private var unit = "each"
    @State private var camera = false
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var scanning = false
    @State private var message: String?
    @State private var savedCartID: UUID?
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var itemName = ""
    @State private var dictatingName = false
    private enum InputField: Hashable { case name, price }
    @FocusState private var focusedInput: InputField?
    private var category: BudgetCategory? { store.ledger.categories.first { $0.id == categoryID } }
    private var cartPurchased: Bool { store.ledger.groceries.first { $0.id == savedCartID }?.purchasedAt != nil }
    private var unitPrice: Int64? { Money.cents(amount) }
    private var total: Int64? { unitPrice.map { $0 * Int64(quantity) } }
    private var canAdd: Bool {
        !scanning && savedCartID == nil &&
        (!itemName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (unitPrice ?? 0) > 0) &&
        (amount.isEmpty || (unitPrice ?? 0) > 0)
    }
    private var decision: ShoppingDecision? { guard let c = category, let value = total, value > 0, value <= 99_999_999_999 else { return nil }; return store.ledger.shopping(amount: value, category: c) }
    var body: some View {
        PaperScreen {
            PaperCard {
                HStack(alignment: .top) {
                    TextField("Item or purchase name", text: $itemName, prompt: .hint("Item or purchase name"), axis: .vertical)
                        .lineLimit(1...3)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                        .simultaneousGesture(TapGesture().onEnded { focusedInput = .name })
                        .focused($focusedInput, equals: .name)
                        .submitLabel(.done)
                        .onSubmit { focusedInput = nil }
                        .accessibilityLabel("Item or purchase name")
                        .accessibilityIdentifier("shopping-item-name")
                    Button { focusedInput = nil; dictatingName = true } label: {
                        Image(systemName: "mic").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("Dictate item name")
                }
                if textSize.isAccessibilitySize {
                    priceInput
                    quantityControl
                } else {
                    HStack(spacing: 8) { priceInput; quantityControl }
                }
                if let total, total > 0 {
                    PaperDivider()
                    AmountRow(label: "Total · \(quantity) × \(unit)", amount: total).accessibilityIdentifier("shopping-total")
                }
                if scanning { ProgressView("Reading label…") }
                if let message { Text(message).font(.caption).foregroundStyle(Ink.warning) }
                Picker("Category", selection: $categoryID) { Text("Choose an envelope").tag(UUID?.none); ForEach(store.ledger.categories) { Text($0.name).tag(Optional($0.id)) } }.pickerStyle(.menu)
            }.disabled(scanning)
            if let decision {
                PaperCard {
                    Label(decision.fits ? "Within your recorded budget" : "This needs a second look", systemImage: decision.fits ? "checkmark.circle" : "exclamationmark.triangle").font(.headline).foregroundStyle(decision.fits ? Ink.accent : Ink.warning)
                    if !decision.hasAccount { Text("Add an account balance before checking available cash.").font(.subheadline) }
                    AmountRow(label: "Category after purchase", amount: decision.categoryAfter)
                    AmountRow(label: "Cash after purchase & bills", amount: decision.cashAfter)
                    Text(decision.fits ? "This amount fits both checks using your recorded balances." : "The purchase exceeds your category allocation, cash after bills, or both.").font(.subheadline).foregroundStyle(Ink.muted)
                }
            }
            Button(savedCartID == nil ? "Add to Cart" : (cartPurchased ? "Purchase Recorded" : "Added to Cart"), systemImage: savedCartID == nil ? "cart.badge.plus" : "checkmark") { addToCart() }
                .buttonStyle(PrimaryButton()).disabled(!canAdd).accessibilityIdentifier("shopping-add-cart")
            if savedCartID != nil { Text(cartPurchased ? "Saved in today’s purchases." : "Saved in today’s grocery list. No money spent.").font(.caption).foregroundStyle(Ink.muted).accessibilityIdentifier("shopping-cart-confirmation") }
            Button("Record Purchase") { record = true }.buttonStyle(SecondaryButton()).disabled(decision?.hasAccount != true || scanning || cartPurchased).accessibilityIdentifier("shopping-record-purchase")
            if store.ledger.isDemo { Label("You’re checking sample data", systemImage: "sparkle").font(.footnote) }
        }.animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: decision != nil)
            .paperTitle("Shopping Mode")
            .pullToRefresh(.planning)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        focusedInput = nil
                        if CameraPicker.isAvailable { camera = true }
                        else { choosingPhoto = true }
                    } label: { Image(systemName: "text.viewfinder").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Scan price label").accessibilityIdentifier("shopping-scan-label").disabled(scanning)
                    .contextMenu { Button("Choose label photo", systemImage: "photo") { focusedInput = nil; choosingPhoto = true } }
                }
            }
            // Not a keyboard toolbar: that is an invisible strip across the screen, and it blocked taps on Add to Cart.
            .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                if focusedInput != nil {
                    Button { focusedInput = nil } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .frame(width: 48, height: 44)
                            .background(.regularMaterial, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).foregroundStyle(Ink.heading)
                    .padding(.trailing, 16).padding(.vertical, 6)
                    .accessibilityLabel("Hide keyboard")
                    .accessibilityIdentifier("shopping-hide-keyboard")
                }
            }
            .onChange(of: itemName) { _, _ in savedCartID = nil }
            .onChange(of: amount) { _, _ in savedCartID = nil }
            .onChange(of: quantity) { _, _ in savedCartID = nil }
            // Otherwise the number keyboard comes back after the menu, over the budget check and Add to Cart.
            .onChange(of: categoryID) { _, _ in focusedInput = nil }
            .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
            .onChange(of: photo) { _, item in Task {
                do { if let data = try await item?.loadTransferable(type: Data.self) { await scan(data) } }
                catch { message = "Could not load this photo. Try another image." }
            } }
            .sheet(isPresented: $camera) { CameraPicker { data in Task { await scan(data) } } }
            .sheet(isPresented: $dictatingName) {
                NavigationStack { ItemDictationView(vocabulary: store.ledger.itemDictationVocabulary(current: itemName)) { itemName = $0 } }
            }
            .sheet(isPresented: $record) { NavigationStack { ExpenseForm(initialAmount: total.map(Money.input) ?? "", initialCategory: categoryID, initialMerchant: itemName, groceryID: savedCartID) } }
    }
    private var priceInput: some View {
        HStack(spacing: 4) {
            Text("$").font(.title.bold())
            TenderField("0.00", text: $amount, numeric: true)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { focusedInput = .price })
                .focused($focusedInput, equals: .price)
                .font(.title.bold()).accessibilityLabel("Price per item in US dollars")
                .accessibilityIdentifier("shopping-unit-price")
        }.frame(maxWidth: .infinity)
    }
    private var quantityControl: some View {
        Picker("Quantity", selection: $quantity) {
            ForEach(1...99, id: \.self) { value in
                Text("\(value)").font(.body.monospacedDigit()).tag(value)
            }
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        .frame(width: 108, height: 116)
        .clipped()
        .accessibilityLabel("Quantity")
        .accessibilityIdentifier("shopping-quantity")
    }
    private func addToCart() {
        guard canAdd else { return }
        var file: String?
        do {
            if let imageData, unitPrice != nil { file = try store.attach(imageData, extension: "jpg") }
            let name = itemName.trimmingCharacters(in: .whitespacesAndNewlines)
            let observations = unitPrice.map { [PriceObservation(price: $0, store: "", photo: file)] } ?? []
            let item = GroceryItem(name: name.isEmpty ? "Shopping item" : name, quantity: quantity, unit: unit,
                                   observations: observations, plannedAt: Date(), remind: false)
            if store.update({ $0.groceries.append(item) }) {
                savedCartID = item.id
                focusedInput = nil
                message = nil
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                if let file { try? FileManager.default.removeItem(at: store.attachmentURL(file)) }
                message = "Couldn’t save this item. Please try again."
            }
        } catch { message = "Couldn’t save the label photo. Please try again." }
    }
    private func scan(_ data: Data) async {
        focusedInput = nil
        guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85), jpeg.count <= 20_000_000 else {
            message = "Choose a photo under 20 MB."; return
        }
        scanning = true
        focusedInput = nil
        savedCartID = nil
        defer { scanning = false }
        // Never carry a previous item's price into an ambiguous new scan.
        amount = ""; itemName = ""; unit = "each"; imageData = nil
        do {
            let label = ShelfLabelParser.parse(try await ReceiptOCR.read(jpeg))
            itemName = label.name ?? ""
            amount = label.price.map(Money.input) ?? ""
            unit = label.unit ?? "each"
            imageData = jpeg
            message = label.price == nil ? "Price is unclear. Enter the shelf price, or save the item without a price." : "Check the scanned price before adding."
        } catch { message = "Couldn’t read the label. Enter the item or price here." }

    }
}
