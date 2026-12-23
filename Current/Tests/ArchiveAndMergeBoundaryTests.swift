import XCTest
@testable import TenderCore

final class ArchiveRelationshipBoundaryTests: XCTestCase {
    private func fixture() -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Synthetic wallet", available: 10_000)]
        return ledger
    }

    func testExpenseArchiveReopensGroceryAndRestoreRecoversPurchaseLink() throws {
        var ledger = fixture()
        let expense = Expense(merchant: "Synthetic purchase", amount: 250, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        try ledger.record(expense)
        let purchased = Date(timeIntervalSince1970: 1_700_000_000)
        let grocery = GroceryItem(name: "Milk", checked: true, purchasedAt: purchased, expenseID: expense.id)
        ledger.groceries = [grocery]
        ledger.archiveExpense(expense.id)
        XCTAssertFalse(ledger.groceries[0].checked)
        XCTAssertNil(ledger.groceries[0].expenseID)
        XCTAssertNil(ledger.groceries[0].purchasedAt)
        try ledger.restoreExpense(expense.id)
        XCTAssertEqual(ledger.groceries[0], grocery)
        XCTAssertEqual(ledger.available, 9750)
        XCTAssertTrue(ledger.archivedItems?.expenses.isEmpty == true)
    }

    func testArchivedItemCountFollowsArchiveAndRestore() throws {
        var ledger = fixture()
        XCTAssertEqual(ledger.archivedItemCount, 0)
        let expense = Expense(merchant: "Synthetic purchase", amount: 250, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        try ledger.record(expense)
        ledger.archiveExpense(expense.id)
        XCTAssertEqual(ledger.archivedItemCount, 1)
        try ledger.restoreExpense(expense.id)
        XCTAssertEqual(ledger.archivedItemCount, 0)
        ledger.accounts[0].isArchived = true
        XCTAssertEqual(ledger.archivedItemCount, 1)
    }

    func testRestoringOldExpenseDoesNotOverwriteGroceryRelinkedToNewPurchase() throws {
        var ledger = fixture()
        let old = Expense(merchant: "Old", amount: 250, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        let replacement = Expense(merchant: "New", amount: 300, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        try ledger.record(old); ledger.groceries = [GroceryItem(name: "Milk", checked: true, expenseID: old.id)]
        ledger.archiveExpense(old.id)
        try ledger.record(replacement)
        ledger.groceries[0].expenseID = replacement.id
        ledger.groceries[0].checked = true
        let currentGrocery = ledger.groceries[0]
        try ledger.restoreExpense(old.id)
        XCTAssertEqual(ledger.groceries[0], currentGrocery)
        XCTAssertEqual(ledger.expenses.count, 2)
    }

    func testRestoringEnvelopeDoesNotUndoExplicitRecategorization() throws {
        var ledger = fixture(); let oldCategory = ledger.categories[0], chosen = ledger.categories[1]
        let expense = Expense(merchant: "Synthetic purchase", amount: 250, categoryID: oldCategory.id, accountID: ledger.accounts[0].id)
        try ledger.record(expense, deductFromBalance: false)
        ledger.archiveCategories([oldCategory.id])
        ledger.expenses[0].categoryID = chosen.id
        ledger.restoreCategory(oldCategory.id)
        XCTAssertEqual(ledger.expenses[0].categoryID, chosen.id)
        XCTAssertTrue(ledger.categories.contains { $0.id == oldCategory.id })
        XCTAssertNoThrow(try ledger.validated())
    }

    func testRestoringGroceryWithoutItsDeletedPurchaseReopensPlan() throws {
        var ledger = fixture()
        let expense = Expense(merchant: "Synthetic purchase", amount: 250, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        try ledger.record(expense)
        let grocery = GroceryItem(name: "Milk", checked: true, purchasedAt: Date(), expenseID: expense.id)
        ledger.groceries = [grocery]
        ledger.archiveGrocery(grocery.id)
        ledger.removeExpense(id: expense.id)
        ledger.restoreGrocery(grocery.id)
        XCTAssertFalse(ledger.groceries[0].checked)
        XCTAssertNil(ledger.groceries[0].expenseID)
        XCTAssertNil(ledger.groceries[0].purchasedAt)
        ledger.restoreGrocery(grocery.id)
        XCTAssertEqual(ledger.groceries.count, 1)
    }

    func testRestoringBillAfterCategoryRemovalCreatesValidFallback() throws {
        var ledger = fixture(); let category = ledger.categories[0]
        let bill = RecurringBill(name: "Synthetic renewal", amount: 500, categoryID: category.id, nextDue: Date())
        ledger.recurring = [bill]; ledger.archiveRecurring(bill.id)
        ledger.removeCategories([category.id])
        ledger.restoreRecurring(bill.id)
        XCTAssertEqual(ledger.recurring.count, 1)
        let fallback = try XCTUnwrap(ledger.categories.first { $0.name == "Uncategorized" })
        XCTAssertEqual(ledger.recurring[0].categoryID, fallback.id)
        XCTAssertEqual(ledger.recurring[0].id, bill.id)
        XCTAssertNoThrow(try ledger.validated())
    }

    func testRestoringExpenseToArchivedAccountFailsWithoutChangingArchiveOrBalance() throws {
        var ledger = fixture()
        let expense = Expense(merchant: "Synthetic purchase", amount: 250, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        try ledger.record(expense); ledger.archiveExpense(expense.id)
        ledger.archiveAccount(expense.accountID)
        let original = ledger
        XCTAssertThrowsError(try ledger.restoreExpense(expense.id))
        XCTAssertEqual(ledger, original)
    }

    func testRemovingArchivedAccountExpenseCannotRefundInactiveBalance() throws {
        var ledger = fixture()
        let expense = Expense(merchant: "Synthetic purchase", amount: 250, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id)
        try ledger.record(expense); ledger.archiveAccount(expense.accountID)
        ledger.removeExpense(id: expense.id)
        XCTAssertEqual(ledger.accounts[0].available, 9750)
        XCTAssertEqual(ledger.available, 0)
    }
}

final class CloudMergeBoundaryTests: XCTestCase {
    func testIndependentFieldsOfSameRecordMergeByIdentity() throws {
        var base = Ledger.empty(); base.groceries = [GroceryItem(name: "Milk")]
        var local = base, remote = base
        local.groceries[0].quantity = 3
        remote.groceries[0].storeName = "Synthetic market"
        let merged = try CloudLedgerMerge.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(merged.groceries.count, 1)
        XCTAssertEqual(merged.groceries[0].quantity, 3)
        XCTAssertEqual(merged.groceries[0].storeName, "Synthetic market")
    }

    func testIndependentAdditionsFromBothSidesAreRetainedExactlyOnce() throws {
        let base = Ledger.empty(); var local = base, remote = base
        let phone = GroceryItem(name: "Phone grocery"), cloud = GroceryItem(name: "Cloud grocery")
        local.groceries = [phone]; remote.groceries = [cloud]
        let merged = try CloudLedgerMerge.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(merged.groceries.map(\.id), [cloud.id, phone.id])
        XCTAssertEqual(Set(merged.groceries.map(\.name)), ["Cloud grocery", "Phone grocery"])
    }

    func testUnchangedRecordCanBeDeletedAlongsideUnrelatedPhoneEdit() throws {
        var base = Ledger.empty(); base.groceries = [GroceryItem(name: "Remove me")]
        var local = base, remote = base
        local.profileName = "Synthetic member"
        remote.groceries = []
        let merged = try CloudLedgerMerge.merge(base: base, local: local, remote: remote)
        XCTAssertTrue(merged.groceries.isEmpty)
        XCTAssertEqual(merged.profileName, "Synthetic member")
    }

    func testOneSidedReorderRetainsRemoteFieldEdit() throws {
        let base = Ledger.empty(); var local = base, remote = base
        local.categories.reverse()
        remote.categories[0].name = "Reviewed name"
        let merged = try CloudLedgerMerge.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(merged.categories.map(\.id), local.categories.map(\.id))
        XCTAssertEqual(merged.categories.last?.name, "Reviewed name")
    }

    func testConflictingReordersIdentifyOrderConflict() {
        let base = Ledger.empty(); var local = base, remote = base
        local.categories.swapAt(0, 1)
        remote.categories.swapAt(1, 2)
        XCTAssertThrowsError(try CloudLedgerMerge.merge(base: base, local: local, remote: remote)) { error in
            guard case CloudMergeError.conflict(let paths) = error else { return XCTFail("Expected merge conflict, received \(error)") }
            XCTAssertTrue(paths.contains("categories.order"))
        }
    }

    func testNestedConflictingFieldsIdentifyRecordWithoutMutatingInputs() {
        var base = Ledger.empty(); base.groceries = [GroceryItem(name: "Milk")]
        var local = base, remote = base
        local.groceries[0].quantity = 2; remote.groceries[0].quantity = 3
        XCTAssertThrowsError(try CloudLedgerMerge.merge(base: base, local: local, remote: remote)) { error in
            guard case CloudMergeError.conflict(let paths) = error else { return XCTFail("Expected merge conflict, received \(error)") }
            XCTAssertTrue(paths.contains("groceries." + base.groceries[0].id.uuidString + ".quantity"))
        }
        XCTAssertEqual(local.groceries[0].quantity, 2)
        XCTAssertEqual(remote.groceries[0].quantity, 3)
    }

    func testFirstConnectionPreservesLocalPhotoAndNameWhileImportingCloudRecords() throws {
        var local = Ledger.empty(), remote = Ledger.empty()
        local.profileName = "Phone name"
        local.profilePhoto = ProfilePhoto(originalImage: "local-original.jpg", croppedImage: "local-avatar.jpg", crop: ProfilePhotoCrop())
        remote.profileName = "Cloud name"
        remote.groceries = [GroceryItem(name: "Cloud grocery")]
        let merged = try CloudLedgerMerge.merge(base: nil, local: local, remote: remote)
        XCTAssertEqual(merged.profilePhoto, local.profilePhoto)
        XCTAssertEqual(merged.profileName, "Phone name")
        XCTAssertEqual(merged.groceries.map(\.name), ["Cloud grocery"])
    }
}
