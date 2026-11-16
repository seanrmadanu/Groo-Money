import XCTest
@testable import TenderCore

final class BankActivityBoundaryTests: XCTestCase {
    private func transaction(_ id: String = "one", date: String = "2026-01-10", amount: Int64 = 1000) -> BankTransaction {
        BankTransaction(id: "production:synthetic:" + id, accountKey: "production:checking", merchant: "Synthetic service",
                        amountCents: amount, currency: "USD", date: date, pending: false, category: "GENERAL", isTransfer: false)
    }
    private func fixture() -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Synthetic checking", available: 10_000, bankAccountKey: "production:checking")]
        return ledger
    }

    func testInvalidCalendarDatesCannotBecomeRecordablePurchases() {
        for date in ["2025-02-29", "2026-04-31", "2026-00-10", "2026-13-10", "2026-01-00", "1899-12-31", "10000-01-01", "2026/01/10", "not-a-date"] {
            let transaction = transaction(date: date)
            XCTAssertNil(transaction.purchaseDate, date)
            XCTAssertFalse(transaction.canRecord, date)
        }
        XCTAssertNotNil(transaction(date: "2024-02-29").purchaseDate)
        XCTAssertTrue(transaction(date: "2024-02-29").canRecord)
    }

    func testOnlyPostedPositiveUSDPurchasesCanBeRecorded() {
        let mutations: [(String, (inout BankTransaction) -> Void)] = [
            ("pending", { $0.pending = true }), ("transfer", { $0.isTransfer = true }),
            ("credit", { $0.amountCents = -1000 }), ("zero", { $0.amountCents = 0 }),
            ("foreign currency", { $0.currency = "EUR" }), ("unknown currency", { $0.currency = nil })
        ]
        for (name, mutate) in mutations {
            var transaction = transaction(); mutate(&transaction)
            XCTAssertFalse(transaction.canRecord, name)
        }
    }

    func testIgnoredAndAlreadyTrackedSubscriptionsAreNotSuggestedAgain() throws {
        var ledger = fixture()
        let charges = [transaction("january", date: "2026-01-10"), transaction("february", date: "2026-02-10")]
        try ledger.receiveBankActivity([BankActivityItem(id: "synthetic", transactions: charges)])
        let suggestion = try XCTUnwrap(ledger.subscriptionSuggestions.first)
        ledger.ignoredSubscriptionIDs = [suggestion.id]
        XCTAssertTrue(ledger.subscriptionSuggestions.isEmpty)
        ledger.ignoredSubscriptionIDs = []
        ledger.recurring = [RecurringBill(name: "SYNTHETIC-Service", amount: 1000, categoryID: ledger.categories[0].id, nextDue: Date())]
        XCTAssertTrue(ledger.subscriptionSuggestions.isEmpty)
    }

    func testIrregularTimingAndLargePriceChangesDoNotSuggestRecurringCharge() throws {
        var ledger = fixture()
        let cases = [
            [transaction("one", date: "2026-01-01"), transaction("two", date: "2026-01-14")],
            [transaction("one", date: "2026-01-01", amount: 1000), transaction("two", date: "2026-02-01", amount: 1300)]
        ]
        for charges in cases {
            try ledger.receiveBankActivity([BankActivityItem(id: "synthetic", transactions: charges)])
            XCTAssertTrue(ledger.subscriptionSuggestions.isEmpty)
        }
    }

    func testWeeklyAndYearlyEvidenceProduceCorrespondingSuggestions() throws {
        for (dates, expected) in [(["2026-01-01", "2026-01-08"], BillingCycle.weekly), (["2025-01-01", "2026-01-01"], .yearly)] {
            var ledger = fixture()
            let charges = [transaction("one", date: dates[0]), transaction("two", date: dates[1])]
            try ledger.receiveBankActivity([BankActivityItem(id: "synthetic", transactions: charges)])
            let suggestion = try XCTUnwrap(ledger.subscriptionSuggestions.first)
            XCTAssertEqual(suggestion.cycle, expected)
            XCTAssertEqual(suggestion.occurrences, 2)
            XCTAssertEqual(suggestion.amount, 1000)
        }
    }

    func testPossibleChargeAfterCancellationUsesNewestPostedMerchantMatch() throws {
        var ledger = fixture()
        let old = transaction("old", date: "2026-01-01"), first = transaction("first", date: "2026-01-11"), newest = transaction("newest", date: "2026-01-12")
        var pending = transaction("pending", date: "2026-01-13"); pending.pending = true
        var unrelated = transaction("unrelated", date: "2026-01-14"); unrelated.merchant = "Different merchant"
        try ledger.receiveBankActivity([BankActivityItem(id: "synthetic", transactions: [old, first, newest, pending, unrelated])])
        var bill = RecurringBill(name: "SYNTHETIC-Service", amount: 1000, categoryID: ledger.categories[0].id, nextDue: Date())
        XCTAssertNil(ledger.possibleChargeAfterCancellation(bill))
        bill.cancelledAt = transaction(date: "2026-01-10").purchaseDate
        XCTAssertEqual(ledger.possibleChargeAfterCancellation(bill)?.id, newest.id)
        bill.name = "---"
        XCTAssertNil(ledger.possibleChargeAfterCancellation(bill))
    }

    func testPendingAnnotationMergeRetainsBothNotesAndDeduplicatesReceiptFiles() throws {
        var ledger = fixture()
        var pending = transaction("pending"); pending.pending = true
        var posted = transaction("posted"); posted.pendingID = pending.id
        try ledger.receiveBankActivity([BankActivityItem(id: "synthetic", transactions: [pending, posted])])
        try ledger.saveBankTransactionDetails(BankTransactionDetails(note: "Posted note", attachments: ["posted.jpg", "shared.jpg"]), for: posted.id)
        // Save the predecessor through the initial ledger, before the posted alias exists.
        var earlier = fixture()
        try earlier.receiveBankActivity([BankActivityItem(id: "synthetic", transactions: [pending])])
        var earlierDetails = BankTransactionDetails(note: "Pending note", attachments: ["pending.jpg", "shared.jpg"])
        earlierDetails.assistantLastEdit = AssistantOrigin(provider: .claude, actionID: "synthetic-action", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        try earlier.saveBankTransactionDetails(earlierDetails, for: pending.id)
        ledger.bankTransactionDetails?[pending.id] = earlier.bankTransactionDetails?[pending.id]
        try ledger.receiveBankActivity([BankActivityItem(id: "synthetic", transactions: [posted])])
        XCTAssertEqual(ledger.bankTransactionDetails?[posted.id]?.note, "Posted note\nPending note")
        XCTAssertEqual(ledger.bankTransactionDetails?[posted.id]?.attachments, ["pending.jpg", "posted.jpg", "shared.jpg"])
        XCTAssertEqual(ledger.bankTransactionDetails?[posted.id]?.assistantLastEdit, earlierDetails.assistantLastEdit)
        XCTAssertNil(ledger.bankTransactionDetails?[pending.id])
    }
}

final class ExpenseEditingBoundaryTests: XCTestCase {
    private func fixture() throws -> Ledger {
        var ledger = Ledger.empty(); ledger.accounts = [Account(name: "Synthetic wallet", available: 10_000)]
        try ledger.record(Expense(merchant: "Synthetic purchase", amount: 500, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id))
        return ledger
    }

    func testInvalidManualEditsAreAtomic() throws {
        let cases: [(String, String, Int64, Date, UUID?, String)] = [
            ("empty merchant", " \n", 500, .distantPast, nil, ""),
            ("long merchant", String(repeating: "x", count: 201), 500, .distantPast, nil, ""),
            ("zero amount", "Shop", 0, .distantPast, nil, ""),
            ("oversized amount", "Shop", 100_000_000_000, .distantPast, nil, ""),
            ("future date", "Shop", 500, .distantFuture, nil, ""),
            ("unknown category", "Shop", 500, .distantPast, UUID(), ""),
            ("long note", "Shop", 500, .distantPast, nil, String(repeating: "x", count: 10_001))
        ]
        for (name, merchant, amount, date, category, note) in cases {
            var ledger = try fixture(); let original = ledger
            XCTAssertThrowsError(try ledger.editManualExpense(original: ledger.expenses[0], merchant: merchant, amount: amount, date: date,
                categoryID: category ?? ledger.categories[0].id, note: note), name)
            XCTAssertEqual(ledger, original, name)
        }
    }

    func testImportedAndArchivedAccountPurchasesCannotBeManuallyCorrected() throws {
        var ledger = try fixture()
        ledger.expenses[0].importedFromBank = true
        var original = ledger
        XCTAssertThrowsError(try ledger.editManualExpense(original: ledger.expenses[0], merchant: "Changed", amount: 600,
            date: ledger.expenses[0].date, categoryID: ledger.categories[0].id, note: ""))
        XCTAssertEqual(ledger, original)
        ledger.expenses[0].importedFromBank = nil
        ledger.archiveAccount(ledger.accounts[0].id)
        original = ledger
        XCTAssertThrowsError(try ledger.editManualExpense(original: ledger.expenses[0], merchant: "Changed", amount: 600,
            date: ledger.expenses[0].date, categoryID: ledger.categories[0].id, note: ""))
        XCTAssertEqual(ledger, original)
    }
}

final class ReceiptAndMoneyBoundaryTests: XCTestCase {
    func testFullPaymentNumberIsNeverPreservedInReceiptMetadata() {
        let receipt = ReceiptParser.parse("Synthetic shop\nVISA 4111111111111111\nTOTAL 1.00")
        XCTAssertEqual(receipt.payment, "Visa")
        XCTAssertEqual(receipt.total, 100)
        XCTAssertFalse(receipt.payment?.contains("4111") == true)
        XCTAssertTrue(receipt.items.isEmpty)
    }

    func testTotalOnFollowingLineAndQuantitiesDoNotIncludeTaxOrSavings() {
        let receipt = ReceiptParser.parse("Synthetic shop\n3 x Apples 6.00\nBread 2.00\nTax 0.80\nTotal savings 1.00\nAmount due\n$8.80")
        XCTAssertEqual(receipt.total, 880)
        XCTAssertEqual(receipt.items.map(\.name), ["Apples", "Bread"])
        XCTAssertEqual(receipt.itemCount, 4)
        XCTAssertEqual(receipt.items.map(\.total), [600, 200])
    }

    func testInvalidReceiptDateIsLeftForReview() {
        XCTAssertNil(ReceiptParser.parse("Synthetic shop\n02/30/2026\nTotal 1.00").date)
    }

    func testMoneyInputRetainsNegativeCentsAndMinimumIntegerWithoutOverflow() {
        XCTAssertEqual(Money.input(-1), "-0.01")
        XCTAssertEqual(Money.input(-105), "-1.05")
        XCTAssertEqual(Money.input(.min), "-92233720368547758.08")
        XCTAssertEqual(Money.input(99_999_999_999), "999999999.99")
        XCTAssertEqual(Money.format(-105), "-$1.05")
    }

    func testRecurringMonthlyEquivalentsRoundToNearestCent() {
        let date = Date(timeIntervalSince1970: 1_700_000_000), category = UUID()
        XCTAssertEqual(RecurringBill(name: "Monthly", amount: 1200, categoryID: category, nextDue: date).monthlyEquivalent, 1200)
        XCTAssertEqual(RecurringBill(name: "Yearly", amount: 1201, categoryID: category, nextDue: date, cycle: .yearly).monthlyEquivalent, 100)
        XCTAssertEqual(RecurringBill(name: "Weekly", amount: 100, categoryID: category, nextDue: date, cycle: .weekly).monthlyEquivalent, 433)
    }
}
