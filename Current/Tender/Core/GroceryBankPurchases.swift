import Foundation

extension GroceryItem {
    var hasValidBankPurchaseLink: Bool {
        guard let bankPurchaseID else { return true }
        return !bankPurchaseID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            bankPurchaseID.count <= 500 && bankPurchaseID.rangeOfCharacter(from: .controlCharacters) == nil && purchasedAt != nil && checked
    }

    mutating func removeBankPurchase(manualDate: Date?) {
        bankPurchaseID = nil
        purchasedAt = manualDate
        checked = manualDate != nil
    }
}

extension Ledger {
    public var groceryBankPurchases: [BankTransaction] {
        let activeKeys = Set(activeAccounts.compactMap(\.bankAccountKey))
        let now = Date()
        return (bankActivity ?? []).flatMap(\.transactions).filter {
            activeKeys.contains($0.accountKey) && $0.canRecord && ($0.purchaseDate ?? .distantFuture) <= now
        }
    }

    public func groceryBankPurchase(id: String) -> BankTransaction? {
        guard let purchase = (bankActivity ?? []).lazy.flatMap(\.transactions).first(where: { $0.id == id }),
              purchase.canRecord, let date = purchase.purchaseDate, date <= Date(),
              activeAccounts.contains(where: { $0.bankAccountKey == purchase.accountKey }) else { return nil }
        return purchase
    }

    public mutating func linkGroceryPurchase(_ itemID: UUID, to transactionID: String, replacing priorID: String? = nil) throws {
        guard let index = groceries.firstIndex(where: { $0.id == itemID }),
              groceries[index].bankPurchaseID == priorID || groceries[index].bankPurchaseID == transactionID,
              let purchase = groceryBankPurchase(id: transactionID),
              let date = purchase.purchaseDate else { throw LedgerError.staleEdit }
        groceries[index].bankPurchaseID = purchase.id
        groceries[index].purchasedAt = date
        groceries[index].checked = true
    }

    public mutating func unlinkGroceryPurchase(_ itemID: UUID, from transactionID: String) throws {
        guard let index = groceries.firstIndex(where: { $0.id == itemID && $0.bankPurchaseID == transactionID }) else {
            throw LedgerError.staleEdit
        }
        let manualDate = expenses.first { $0.id == groceries[index].expenseID }?.date
        groceries[index].removeBankPurchase(manualDate: manualDate)
    }

    mutating func reconcileGroceryBankPurchases(incoming: [String: BankTransaction], previousIDs: Set<String>) {
        let now = Date()
        for index in groceries.indices {
            guard let id = groceries[index].bankPurchaseID, previousIDs.contains(id) || incoming[id] != nil else { continue }
            if let transaction = incoming[id], transaction.canRecord, let date = transaction.purchaseDate, date <= now {
                groceries[index].purchasedAt = date
            } else {
                let manualDate = expenses.first { $0.id == groceries[index].expenseID }?.date
                groceries[index].removeBankPurchase(manualDate: manualDate)
            }
        }
    }

    mutating func clearGroceryBankPurchases() {
        let dates = expenses.reduce(into: [UUID: Date]()) { $0[$1.id] = $1.date }
        func cleaned(_ items: [GroceryItem]) -> [GroceryItem] {
            items.map { item in
                guard item.bankPurchaseID != nil else { return item }
                var item = item
                item.removeBankPurchase(manualDate: item.expenseID.flatMap { dates[$0] })
                return item
            }
        }
        groceries = cleaned(groceries)
        if var archive = archivedItems {
            archive.groceries = cleaned(archive.groceries)
            for index in archive.expenses.indices {
                archive.expenses[index].groceryLinks = cleaned(archive.expenses[index].groceryLinks)
            }
            archivedItems = archive
        }
        if var cards = archivedCards {
            for index in cards.indices { cards[index].groceries = cleaned(cards[index].groceries) }
            archivedCards = cards
        }
    }
}
