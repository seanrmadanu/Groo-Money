import SwiftUI
import PhotosUI
import QuickLook
import CryptoKit
import PDFKit
import UniformTypeIdentifiers

struct GroceryView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var sheet: SheetRoute?
    @State private var item: GroceryItem?
    @State private var selectedDate = Date()
    @State private var adding = false
    @State private var importingReceipt = false
    @State private var quickName = ""
    @Environment(\.settingsShortcut) private var settingsShortcut
    private var items: [GroceryItem] { items(on: selectedDate) }
    private func items(on selectedDate: Date) -> [GroceryItem] {
        let calendar = Calendar.current
        return store.ledger.groceries.filter { item in
            calendar.isDate(item.purchasedAt ?? item.plannedAt ?? Date(), inSameDayAs: selectedDate) ||
                (item.bankPurchaseID != nil && item.plannedAt.map { calendar.isDate($0, inSameDayAs: selectedDate) } == true)
        }
    }
    private var estimate: Int64 { items.filter { $0.purchasedAt == nil }.reduce(0) { $0 + ($1.estimatedUnitPrice ?? 0) * Int64($1.quantity) } }
    var body: some View {
        let groceries = items
        PaperScreen {
            PaperPeriodHeader {
                Text(selectedDate, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.title2.weight(.semibold)).foregroundStyle(Ink.heading).accessibilityAddTraits(.isHeader)
                    .onTapGesture(count: 2) { selectedDate = Date() }
                    .accessibilityAction(named: "Return to Today") { selectedDate = Date() }
            } controls: {
                HStack(spacing: 0) {
                    PaperPeriodArrow(symbol: "chevron.backward", label: "Previous day") { changeDay(-1) }
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Button { selectedDate = Date() } label: {
                            PaperPeriodPill(title: CalendarPeriod.day.label(for: selectedDate, relativeTo: context.date), minWidth: 60)
                        }.buttonStyle(.plain).accessibilityHint("Return to the current day")
                    }.fixedSize()
                    PaperPeriodArrow(symbol: "chevron.forward", label: "Next day") { changeDay(1) }
                }
            }
            dayStrip
            HStack(spacing: Gap.small) {
                TextField("Quick add, e.g. Bread", text: $quickName, prompt: Text("Quick add, e.g. Bread").foregroundStyle(Ink.muted))
                    .submitLabel(.done).onSubmit(quickAdd)
                    .padding(.horizontal, Gap.card).frame(minHeight: 46)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: Round.control))
                    .overlay { RoundedRectangle(cornerRadius: Round.control).strokeBorder(Ink.line).allowsHitTesting(false) }
                Button(action: quickAdd) { AddGlyph(size: 46) }
                    .buttonStyle(.plain).disabled(quickName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Add item")
            }
            let done = groceries.filter { $0.checked || $0.purchasedAt != nil }.count
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: Gap.line) {
                        Text("Planned total").font(.subheadline.weight(.medium)).foregroundStyle(Tone.soft)
                        MoneyText(amount: estimate).font(.title.bold()).tracking(-0.7).lineLimit(1).minimumScaleFactor(0.6)
                        Text("\(done) of \(groceries.count) checked off").font(.subheadline).foregroundStyle(Tone.soft)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    ToneRing(fraction: Double(done) / Double(max(1, groceries.count)), line: 5) {
                        Text("\(done)/\(groceries.count)").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5).padding(8)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    }.frame(width: 48, height: 48).accessibilityHidden(true)
                }
                Button { importingReceipt = true } label: {
                    Label("Upload receipt", systemImage: "receipt").font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(Calendar.current.startOfDay(for: selectedDate) > Date())
            }.foregroundStyle(Tone.ink).padding(.horizontal, Gap.card).padding(.top, Gap.card).padding(.bottom, Gap.small)
                .frame(maxWidth: .infinity, alignment: .leading).toneCard(Tone.grocery)
            if groceries.isEmpty {
                EmptyNote(symbol: "basket", title: "Nothing planned for this day.", message: "Add an item, scan a shelf label or dictate a shopping plan.")
            } else {
                PaperCard(spacing: 0) {
                    PaperRows(items: groceries) { grocery in groceryRow(grocery) }
                }
                Text("Open an item to link a posted bank purchase or record a purchase manually.").font(.footnote).foregroundStyle(Ink.muted)
            }
        }.paperTitle("Groceries")
            .toolbar {
                SettingsToolbarButton(shortcut: settingsShortcut)
                AddToolbarButton(name: "Add grocery item") { adding = true }
            }
            .pullToRefresh(.planning)
            .paperPeriodSwipe(changeDay)
            .sheet(isPresented: $importingReceipt) {
                NavigationStack { GroceryReceiptImport(date: selectedDate) }
            }
            .sheet(item: $item) { grocery in NavigationStack { GroceryDetail(itemID: grocery.id) } }
            .sheet(isPresented: $adding) { NavigationStack { GroceryForm(initialDate: selectedDate, onSaved: { selectedDate = $0 }) } }
    }
    private func quickAdd() {
        let name = quickName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let grocery = GroceryItem(name: name, plannedAt: selectedDate)
        if store.update({ $0.groceries.append(grocery) }) { quickName = "" }
    }

    private var dayStrip: some View {
        HStack(spacing: 2) {
            ForEach(-3...3, id: \.self) { offset in
                let date = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) ?? selectedDate
                let count = items(on: date).count
                Button { selectedDate = date } label: {
                    VStack(spacing: 5) {
                        Text(date, format: .dateTime.weekday(.short)).font(.caption2.weight(.medium)).foregroundStyle(offset == 0 ? Tone.soft : Ink.muted)
                        Text(date, format: .dateTime.day()).font(.headline)
                        Circle().fill(offset == 0 ? Tone.ink : Ink.accent).frame(width: 5, height: 5).opacity(count > 0 ? 1 : 0)
                    }.foregroundStyle(offset == 0 ? Tone.ink : Ink.heading)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(offset == 0 ? Tone.grocery : .clear, in: RoundedRectangle(cornerRadius: Round.inner))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue("\(count) items")
                    .accessibilityAddTraits(offset == 0 ? .isSelected : [])
            }
        }
    }

    private func groceryRow(_ grocery: GroceryItem) -> some View {
        let purchased = grocery.purchasedAt != nil
        let symbol = purchased ? "checkmark.seal" : (grocery.checked ? "checkmark" : "basket")
        let status = purchased ? "Purchased" : (grocery.checked ? "Checked" : "Planned")
        return HStack(spacing: 0) {
            if grocery.canToggleChecklist {
                Button {
                    store.update { ledger in
                        guard let index = ledger.groceries.firstIndex(where: { $0.id == grocery.id && $0.canToggleChecklist }) else {
                            throw LedgerError.staleEdit
                        }
                        ledger.groceries[index].checked.toggle()
                    }
                } label: {
                    CategoryIcon(symbol: symbol, isDecorative: false)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: grocery.checked)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(grocery.checked ? Text("Uncheck \(grocery.name)") : Text("Check off \(grocery.name)"))
            }
            Button { item = grocery } label: {
                HStack(spacing: 12) {
                    if !grocery.canToggleChecklist { CategoryIcon(symbol: symbol) }
                    VStack(alignment: .leading, spacing: Gap.line) {
                        HStack { Text(grocery.name).font(.headline); AssistantBadge(origin: grocery.assistantOrigin, edited: grocery.assistantLastEdit) }
                        Text("\(grocery.quantity) × \(grocery.unit) · \(status)").font(.subheadline).foregroundStyle(Ink.muted)
                        if grocery.bankPurchaseID != nil { Label("Transaction linked", systemImage: "link").font(.caption).foregroundStyle(Ink.accent) }
                        if let shop = grocery.storeName, !shop.isEmpty { Text(shop).font(.caption).foregroundStyle(Ink.muted) }
                        if let planned = grocery.plannedAt, !purchased { Text(planned.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(Ink.muted) }
                    }
                    Spacer()
                    if let expense = store.ledger.expenses.first(where: { $0.id == grocery.expenseID }) { Text(Money.format(expense.amount)).monospacedDigit() }
                    else if let price = grocery.estimatedUnitPrice { Text(Money.format(price * Int64(grocery.quantity))).monospacedDigit() }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Ink.muted)
                }.frame(minHeight: 44).padding(.vertical, Gap.row)
                    .padding(.leading, grocery.canToggleChecklist ? Gap.item : 0).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    private func changeDay(_ delta: Int) { selectedDate = Calendar.current.date(byAdding: .day, value: delta, to: selectedDate)! }
}

private struct GroceryReceiptImport: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let date: Date
    @State private var photo: PhotosPickerItem?
    @State private var camera = false
    @State private var importing = false
    @State private var reading = false
    @State private var lines: [ReceiptLine] = []
    @State private var receiptKey: String?
    @State private var message: String?

    var body: some View {
        PaperForm {
            Section {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Choose receipt photo", systemImage: "photo")
                }
                if CameraPicker.isAvailable {
                    Button("Photograph receipt", systemImage: "camera") { camera = true }
                }
                Button("Choose image or PDF", systemImage: "doc") { importing = true }
            } header: {
                Text(date, format: .dateTime.weekday(.wide).month().day())
            }.disabled(reading)
            if reading { ProgressView("Reading receipt…") }
            if let message { Text(message).foregroundStyle(Ink.warning) }
            if !lines.isEmpty {
                Section {
                    ForEach($lines) { $line in
                        HStack {
                            TextField("Item name", text: $line.name, prompt: .hint("Item name"))
                                .accessibilityLabel("Receipt item name")
                            Text("\(line.quantity) ×  \(Money.format(line.total))")
                                .font(.caption).foregroundStyle(Ink.muted)
                        }
                    }.onDelete { lines.remove(atOffsets: $0) }
                } header: {
                    Text("Review receipt items")
                } footer: {
                    Text("Correct abbreviated names to match your plan. Extra items go at the top of the list.")
                }
            }
        }.paperForm().navigationTitle("Upload Receipt").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        guard let receiptKey else { return }
                        if store.update({ try $0.applyGroceryReceipt(lines, key: receiptKey, on: date) }) {
                            Task { await store.refreshReminders() }
                            dismiss()
                        }
                    }.disabled(lines.isEmpty || reading || lines.contains { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                }
            }
            .task(id: photo) {
                guard let photo else { return }
                reset()
                defer { reading = false }
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
                    try await read(data, pdf: false)
                } catch { reportReadError() }
            }
            .sheet(isPresented: $camera) {
                CameraPicker { data in
                    Task { await scan(data, pdf: false) }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .pdf]) { result in
                Task {
                    do {
                        let url = try result.get()
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard (1...20_000_000).contains(size) else {
                            message = "Choose a receipt file under 20 MB."
                            return
                        }
                        await scan(try Data(contentsOf: url), pdf: url.pathExtension.lowercased() == "pdf")
                    } catch { reportReadError() }
                }
            }
    }

    private func reset() {
        reading = true
        lines = []
        receiptKey = nil
        message = nil
    }

    private func scan(_ data: Data, pdf: Bool) async {
        reset()
        defer { reading = false }
        do { try await read(data, pdf: pdf) }
        catch { reportReadError() }
    }

    private func reportReadError() {
        if !Task.isCancelled { message = "Couldn’t read this receipt. Try a clearer photo or a different file." }
    }

    private func read(_ data: Data, pdf: Bool) async throws {
        guard (1...20_000_000).contains(data.count) else {
            message = "Choose a receipt file under 20 MB."
            return
        }
        let parsed: [ReceiptLine]
        if pdf {
            guard let document = PDFDocument(data: data), (1...10).contains(document.pageCount) else {
                message = "Choose a receipt PDF with up to 10 pages."
                return
            }
            var pageLines: [ReceiptLine] = []
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                var items = ReceiptParser.parse(page.string ?? "").items
                if items.isEmpty, let image = page.thumbnail(of: CGSize(width: 1800, height: 2400), for: .mediaBox).jpegData(compressionQuality: 0.9) {
                    items = ReceiptParser.parse(try await ReceiptOCR.read(image)).items
                }
                pageLines.append(contentsOf: items)
            }
            parsed = pageLines
        } else {
            parsed = ReceiptParser.parse(try await ReceiptOCR.read(data)).items
        }
        try Task.checkCancellation()
        guard !parsed.isEmpty else {
            message = "No item lines found. Try a receipt that shows item names and prices."
            return
        }
        guard parsed.count <= 500 else {
            message = "Choose a receipt with up to 500 item lines."
            return
        }
        lines = parsed
        receiptKey = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if store.ledger.groceries.contains(where: { $0.groceryReceiptKey == receiptKey }) {
            message = "This receipt has already been applied."
            lines = []
        }
    }
}

private extension GroceryItem {
    var canToggleChecklist: Bool { purchasedAt == nil && expenseID == nil && bankPurchaseID == nil }
}

struct GroceryForm: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var initialName = ""
    var initialPrice = ""
    var initialDate = Date()
    var onSaved: (Date) -> Void = { _ in }
    @State private var name = ""
    @State private var quantity = 1
    @State private var unit = "each"
    @State private var price = ""
    @State private var shop = ""
    @State private var plannedAt = Date()
    @State private var remind = false
    @State private var dictatingName = false
    @State private var choosingPhoto = false
    @State private var saving = false
    @FocusState private var inputFocused: Bool
    @State private var photo: PhotosPickerItem?
    @State private var camera = false
    @State private var imageData: Data?
    @State private var scanning = false
    @State private var message: String?
    @State private var recordedItem: GroceryItem?
    @State private var initialized = false
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !unit.isEmpty &&
        (price.isEmpty || (Money.cents(price) ?? 0) > 0) && !scanning && !saving &&
        (!remind || plannedAt.addingTimeInterval(-3600) > Date())
    }
    var body: some View {
        PaperForm {
            Section {
                HStack(alignment: .top) {
                    TextField("Item name", text: $name, prompt: .hint("Item name"), axis: .vertical)
                        .lineLimit(2...3).focused($inputFocused).frame(minHeight: 48)
                    Button {
                        inputFocused = false
                        if CameraPicker.isAvailable { camera = true } else { choosingPhoto = true }
                    } label: { Image(systemName: "text.viewfinder").frame(width: 44, height: 44) }
                        .buttonStyle(.borderless).accessibilityLabel("Scan price label")
                        .contextMenu { Button("Choose label photo", systemImage: "photo") { inputFocused = false; choosingPhoto = true } }
                        .disabled(scanning)
                    Button {
                        inputFocused = false
                        dictatingName = true
                    } label: { Image(systemName: "mic").frame(width: 44, height: 44) }
                        .buttonStyle(.borderless).accessibilityLabel("Dictate item name")
                        .accessibilityIdentifier("grocery-dictate-name").disabled(scanning)
                }
                HStack {
                    Text("$")
                    TenderField("Price (optional)", text: $price, numeric: true).focused($inputFocused)
                    Picker("Quantity", selection: $quantity) { ForEach(1...99, id: \.self) { Text("\($0)").tag($0) } }
                        .pickerStyle(.menu).fixedSize().accessibilityLabel("Quantity")
                }
                TenderField("Unit or package size", text: $unit)
                TenderField("Store (optional)", text: $shop)
                DatePicker("When", selection: $plannedAt)
                Toggle("Remind me one hour before", isOn: $remind)
                if remind && plannedAt.addingTimeInterval(-3600) <= Date() {
                    Text("Choose a time more than an hour ahead, or turn the reminder off.").font(.caption).foregroundStyle(Ink.warning)
                }
                if remind && store.notificationPermission == .denied { NotificationsOffNote() }
                if scanning { ProgressView("Reading label…") }
                if let message { Text(message).font(.caption).foregroundStyle(Ink.warning) }
                Button("Record Purchase") { Task { await save(purchase: true) } }.disabled(!valid || (Money.cents(price) ?? 0) <= 0)
            }
        }.paperForm().navigationTitle("Shopping Item").navigationBarTitleDisplayMode(.inline)
            .bottomAdd("Add to Cart", enabled: valid) { Task { await save(purchase: false) } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { inputFocused = false; UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) } }
            }
            .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
            .onAppear { guard !initialized else { return }; initialized = true; name = initialName; price = initialPrice; plannedAt = initialDate }
            .sheet(isPresented: $dictatingName) {
                NavigationStack {
                    ItemDictationView(vocabulary: store.ledger.itemDictationVocabulary(current: name), useShoppingPlan: interpret) { name = $0 }
                }
            }
            .onChange(of: photo) { _, item in Task { do { if let data = try await item?.loadTransferable(type: Data.self) { await scan(data) } } catch { message = "Could not load photo." } } }
            .sheet(isPresented: $camera) { CameraPicker { data in Task { await scan(data) } } }
            .sheet(item: $recordedItem, onDismiss: { dismiss() }) { item in
                NavigationStack { ExpenseForm(initialAmount: Money.input((item.estimatedUnitPrice ?? 0) * Int64(item.quantity)), initialCategory: store.ledger.categories.first(where: { $0.name == "Groceries" })?.id, initialMerchant: item.storeName?.isEmpty == false ? item.storeName! : item.name, groceryID: item.id) }
            }
    }
    private func interpret(_ phrase: String) {
        let draft = ShoppingPlanParser.parse(phrase)
        name = draft.item
        if !draft.store.isEmpty { shop = draft.store }
        if draft.hasExplicitDate { plannedAt = draft.date }
        else if draft.hasExplicitTime {
            let calendar = Calendar.current
            plannedAt = calendar.date(bySettingHour: calendar.component(.hour, from: draft.date), minute: calendar.component(.minute, from: draft.date), second: 0, of: plannedAt) ?? plannedAt
        }
        if draft.hasExplicitTime { remind = plannedAt.addingTimeInterval(-3600) > Date() }
    }
    private func scan(_ data: Data) async {
        guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85), jpeg.count <= 20_000_000 else { message = "Choose a photo under 20 MB."; return }
        scanning = true; defer { scanning = false }; imageData = jpeg; price = ""; name = ""; unit = "each"
        do {
            let label = ShelfLabelParser.parse(try await ReceiptOCR.read(jpeg))
            if let value = label.name { name = value }
            if let value = label.price { price = Money.input(value) }
            if let value = label.unit { unit = value }
            message = label.price == nil ? "Price is unclear or there are multiple offers. Enter the applicable unit price." : "Review the detected name, package size and price. Member offers may have conditions."
        } catch { message = "Label could not be read. You can enter the details manually." }
    }
    private func save(purchase: Bool) async {
        guard valid else { message = "Enter an item, a valid optional price, and a future reminder time."; return }
        saving = true; inputFocused = false
        defer { saving = false }
        if remind && !purchase { _ = await store.enableReminders() }
        var file: String?
        do { if let imageData, Money.cents(price) != nil { file = try store.attach(imageData, extension: "jpg") } }
        catch { message = "Photo could not be saved."; return }
        let observations = Money.cents(price).map { [PriceObservation(price: $0, store: shop, photo: file)] } ?? []
        let item = GroceryItem(name: name.trimmingCharacters(in: .whitespacesAndNewlines), quantity: quantity, unit: unit, observations: observations, plannedAt: plannedAt, storeName: shop, remind: !purchase && remind)
        if store.update({ $0.groceries.append(item) }) {
            onSaved(item.plannedAt ?? plannedAt)
            await store.refreshReminders()
            if purchase { recordedItem = item } else { dismiss() }
        } else if let file { try? FileManager.default.removeItem(at: store.attachmentURL(file)) }
    }
}
struct GroceryDetail: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let itemID: UUID
    @State private var price = ""
    @State private var shop = ""
    @State private var photo: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var ocr = ""
    @State private var reading = false
    @State private var camera = false
    @State private var preview: URL?
    @State private var deleting = false
    @State private var savedPrice = false
    @State private var purchase = false
    @State private var discard = false
    @State private var editingPlan = false
    @State private var linkingTransaction = false
    @FocusState private var inputFocused: Bool
    private var hasDraft: Bool { !price.isEmpty || !shop.isEmpty || imageData != nil }
    private var item: GroceryItem? { store.ledger.groceries.first { $0.id == itemID } }
    var body: some View {
        PaperForm {
            if let item {
                Section(caps: "Shopping plan") {
                    if let date = item.purchasedAt { Text("Purchased \(date.formatted(date: .abbreviated, time: .shortened))") }
                    else {
                        Button("Edit Shopping Plan") { editingPlan = true }
                        DatePicker("Planned for", selection: Binding(get: { self.item?.plannedAt ?? Date() }, set: { value in
                            _ = store.update { ledger in if let i = ledger.groceries.firstIndex(where: { $0.id == itemID }) { ledger.groceries[i].plannedAt = value } }
                            Task { await store.refreshReminders() }
                        }))
                        Button("Record Purchase") { purchase = true }.disabled(item.estimatedUnitPrice == nil)
                    }
                    if let shop = item.storeName, !shop.isEmpty { LabeledContent("Store", value: shop) }
                }
                Section(caps: "Bank transaction") {
                    if let bankID = item.bankPurchaseID {
                        if let transaction = store.ledger.groceryBankPurchase(id: bankID) {
                            Label(transaction.merchant, systemImage: "link")
                            LabeledContent("Transaction total", value: Money.format(transaction.amountCents))
                        } else { Label("Linked transaction unavailable", systemImage: "link") }
                        Button("Change Linked Transaction") { linkingTransaction = true }
                        Button("Unlink Transaction", role: .destructive) {
                            if store.update({ try $0.unlinkGroceryPurchase(itemID, from: bankID) }) {
                                Task { await store.refreshReminders() }
                            }
                        }.accessibilityIdentifier("unlink-grocery-bank-transaction")
                    } else {
                        Button("Link Bank Transaction", systemImage: "link") { linkingTransaction = true }
                            .accessibilityIdentifier("link-grocery-bank-transaction")
                    }
                }.paperListRows()
                Section(caps: "Estimate") { LabeledContent("Per \(item.unit)", value: item.estimatedUnitPrice.map { Money.format($0) } ?? "No prices yet"); Stepper("Quantity: \(item.quantity)", value: Binding(get: { self.item?.quantity ?? 1 }, set: { value in _ = store.update { ledger in if let i = ledger.groceries.firstIndex(where: { $0.id == itemID }) { ledger.groceries[i].quantity = value } } }), in: 1...99) }
                Section {
                    TenderField("Store (optional)", text: $shop).focused($inputFocused)
                    TenderField("Price per \(item.unit) (USD)", text: $price, numeric: true).focused($inputFocused)
                    PhotosPicker(selection: $photo, matching: .images) { Label("Choose Price Photo", systemImage: "photo") }
                    if CameraPicker.isAvailable { Button { camera = true } label: { Label("Photograph Shelf Price", systemImage: "camera") } }
                    if reading { ProgressView("Reading label…") }
                    if imageData != nil { Label("Photo attached", systemImage: "checkmark.circle") }
                    if !ocr.isEmpty { Text(ocr).font(.caption).textSelection(.enabled) }
                    if !price.isEmpty && (Money.cents(price) ?? 0) <= 0 { Text("Enter a price greater than zero, like 3.49, with up to two decimal places.").font(.caption).foregroundStyle(Ink.warning) }
                    Button("Save Price Observation") { save() }.disabled((Money.cents(price) ?? 0) <= 0 || reading)
                    if savedPrice { Label("Price saved", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.green).accessibilityIdentifier("grocery-price-saved") }
                } header: { SectionTitle("Collect a price") } footer: { Text("Enter the price per unit to save. Store and photo are optional. Review any photo text before entering a price; OCR can misread shelf labels.") }
                Section(caps: "Price history") {
                    ForEach(item.observations.sorted { $0.date > $1.date }) { observation in
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent(observation.store.isEmpty ? "Store not specified" : observation.store, value: Money.format(observation.price))
                            Text(observation.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Ink.muted)
                            if let file = observation.photo { Button("View Price Photo") { let url = store.attachmentURL(file); if FileManager.default.fileExists(atPath: url.path) { preview = url } else { store.error = "This price photo isn’t on this device. Restore a complete backup containing this photo." } } }
                        }
                    }
                }
                Section { Button("Delete Item", role: .destructive) { deleting = true } }
            }
        }.paperForm().navigationTitle(item?.name ?? "Grocery Item").navigationBarTitleDisplayMode(.inline)
            .pullToRefresh(.planning)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if hasDraft { Button("Close") { discard = true } } }
                ToolbarItem(placement: .confirmationAction) {
                    if hasDraft { Button("Save Price") { save() }.disabled((Money.cents(price) ?? 0) <= 0 || reading) }
                    else { Button("Done") { dismiss() } }
                }
            }
            .confirmationDialog("Discard this unsaved price?", isPresented: $discard, titleVisibility: .visible) { Button("Discard", role: .destructive) { dismiss() }; Button("Keep Editing", role: .cancel) {} }
            .onChange(of: price) { _, newValue in if !newValue.isEmpty { savedPrice = false } }
            .onChange(of: photo) { _, item in Task { do { if let data = try await item?.loadTransferable(type: Data.self) { await scan(data) } } catch { ocr = "Couldn’t load this image." } } }
            .sheet(isPresented: $camera) { CameraPicker { data in Task { await scan(data) } } }
            .quickLookPreview($preview)
            .sheet(isPresented: $editingPlan) { if let item { NavigationStack { GroceryPlanEditor(item: item) } } }
            .sheet(isPresented: $linkingTransaction) { if let item { NavigationStack { GroceryTransactionPicker(item: item) } } }
            .sheet(isPresented: $purchase) { if let item { NavigationStack { ExpenseForm(initialAmount: Money.input((item.estimatedUnitPrice ?? 0) * Int64(item.quantity)), initialCategory: store.ledger.categories.first(where: { $0.name == "Groceries" })?.id, initialMerchant: item.storeName?.isEmpty == false ? item.storeName! : item.name, groceryID: item.id) } } }
            .confirmationDialog("Move this item and its price history to Archive?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete", role: .destructive) { if store.update({ $0.archiveGrocery(itemID) }) { Task { await store.refreshReminders() }; dismiss() } } }
    }
    private func scan(_ data: Data) async {
        guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.8), jpeg.count <= 20_000_000 else { ocr = "Choose a supported photo under 20 MB."; return }
        imageData = jpeg; reading = true
        defer { reading = false }
        do {
            let label = ShelfLabelParser.parse(try await ReceiptOCR.read(jpeg))
            if let value = label.price { price = Money.input(value) }
            ocr = "Detected: " + (label.name ?? "Unknown item") + " · " + (label.unit ?? "Unknown package size") + ". Review the price above."
        }
        catch { ocr = "Text couldn’t be read. Enter the price above." }
    }
    private func save() {
        guard let cents = Money.cents(price), cents > 0 else { return }
        do {
            let file = try imageData.map { try store.attach($0, extension: "jpg") }
            if store.update({ ledger in if let i = ledger.groceries.firstIndex(where: { $0.id == itemID }) { ledger.groceries[i].observations.append(PriceObservation(price: cents, store: shop.trimmingCharacters(in: .whitespacesAndNewlines), photo: file)) } }) { price = ""; shop = ""; imageData = nil; ocr = ""; photo = nil; savedPrice = true; inputFocused = false }
            else if let file { try? FileManager.default.removeItem(at: store.attachmentURL(file)) }
        } catch { store.error = "Couldn’t save this photo. Check storage and try again." }
    }
}
