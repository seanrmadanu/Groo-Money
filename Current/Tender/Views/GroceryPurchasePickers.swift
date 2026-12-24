import SwiftUI

struct GroceryTransactionPicker: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: GroceryItem
    @State private var search = ""
    private var purchases: [BankTransaction] {
        store.ledger.groceryBankPurchases.filter { search.isEmpty || $0.merchant.localizedStandardContains(search) }
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    var body: some View {
        let purchases = purchases
        let accountNames = Dictionary(uniqueKeysWithValues: store.ledger.activeAccounts.compactMap { account in
            account.bankAccountKey.map { ($0, account.name) }
        })
        List {
            Section {
                if purchases.isEmpty {
                    Text(search.isEmpty ? "No posted purchases are available. Check your bank transactions in Accounts." : "No matching purchases.")
                }
                ForEach(purchases) { transaction in
                    Button {
                        if store.update({ try $0.linkGroceryPurchase(item.id, to: transaction.id, replacing: item.bankPurchaseID) }) {
                            Task { await store.refreshReminders() }
                            dismiss()
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: Gap.line) {
                            BankActivityRow(transaction: transaction)
                            if let account = accountNames[transaction.accountKey] {
                                Text(account).font(.caption).foregroundStyle(Ink.muted)
                            }
                        }
                    }.buttonStyle(.plain).accessibilityIdentifier("grocery-purchase-" + transaction.id)
                }
            } header: { Text(item.name) }
            footer: { Text("Choose the posted charge that included this item. The amount shown is the total charge.") }
                .paperListRows()
        }.paperForm()
            .paperTitle("Link Bank Transaction")
            .pullToRefresh(.accounts)
            .searchable(text: $search, prompt: "Search merchants")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}

struct TransactionGroceryPicker: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let transactionID: String
    @State private var search = ""

    var body: some View {
        let items = store.ledger.groceries.filter { item in
            (item.bankPurchaseID == nil || item.bankPurchaseID == transactionID) &&
                (search.isEmpty || item.name.localizedStandardContains(search))
        }.sorted { ($0.plannedAt ?? .distantPast) > ($1.plannedAt ?? .distantPast) }
        List {
            Section {
                if items.isEmpty { Text(search.isEmpty ? "There are no shopping items available to link." : "No matching shopping items.") }
                ForEach(items) { item in
                    let linked = item.bankPurchaseID == transactionID
                    Button {
                        if store.update({ ledger in
                            if linked { try ledger.unlinkGroceryPurchase(item.id, from: transactionID) }
                            else { try ledger.linkGroceryPurchase(item.id, to: transactionID) }
                        }) { Task { await store.refreshReminders() } }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: Gap.line) {
                                Text(item.name).font(.headline)
                                Text(item.plannedAt?.formatted(date: .abbreviated, time: .omitted) ?? "No planned date")
                                    .font(.caption).foregroundStyle(Ink.muted)
                            }
                            Spacer()
                            Text(linked ? "Unlink" : "Link").foregroundStyle(Ink.accent)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("transaction-shopping-item-" + item.id.uuidString)
                }
            } footer: { Text("Link each item included in this charge. Several items can share the same transaction.") }
                .paperListRows()
        }.paperForm()
            .paperTitle("Link Shopping Items")
            .pullToRefresh(.planning)
            .searchable(text: $search, prompt: "Search shopping items")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}
