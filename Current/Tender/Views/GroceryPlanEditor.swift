import SwiftUI

struct GroceryPlanEditor: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: GroceryItem
    @State private var name = ""
    @State private var shop = ""
    @State private var quantity = 1
    @State private var date = Date()
    @State private var remind = false
    @State private var saving = false
    @State private var dictatingName = false
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (!remind || date.addingTimeInterval(-3600) > Date())
    }
    var body: some View {
        PaperForm {
            Section {
                HStack {
                    TenderField("Item name", text: $name)
                    Button { dictatingName = true } label: {
                        Image(systemName: "mic").frame(width: 44, height: 44)
                    }.buttonStyle(.borderless).accessibilityLabel("Dictate item name")
                }
                TenderField("Store (optional)", text: $shop).accessibilityIdentifier("plan-store")
                Stepper("Quantity: \(quantity)", value: $quantity, in: 1...999)
                DatePicker("When", selection: $date)
                Toggle("Remind me one hour before", isOn: $remind)
                if remind {
                    if date.addingTimeInterval(-3600) <= Date() {
                        Text("Choose a time more than an hour ahead, or turn the reminder off.").foregroundStyle(Ink.warning)
                    }
                    if store.notificationPermission == .denied { NotificationsOffNote() }
                }
            }
        }.paperForm().navigationTitle("Edit Shopping Plan")
            .sheet(isPresented: $dictatingName) {
                NavigationStack { ItemDictationView(vocabulary: store.ledger.itemDictationVocabulary(current: name)) { name = $0 } }
            }
            .onAppear { name = item.name; shop = item.storeName ?? ""; quantity = item.quantity; date = item.plannedAt ?? Date(); remind = item.remind == true }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(!valid || saving) }
            }
    }
    private func save() async {
        guard valid, !saving else { return }
        saving = true; defer { saving = false }
        if remind { _ = await store.enableReminders() }
        if store.update({ ledger in
            guard let i = ledger.groceries.firstIndex(where: { $0.id == item.id }), ledger.groceries[i].purchasedAt == nil else { throw LedgerError.invalidExpense }
            ledger.groceries[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            ledger.groceries[i].storeName = shop.trimmingCharacters(in: .whitespacesAndNewlines)
            ledger.groceries[i].quantity = quantity
            ledger.groceries[i].plannedAt = date
            ledger.groceries[i].remind = remind
        }) { await store.refreshReminders(); dismiss() }
    }
}
