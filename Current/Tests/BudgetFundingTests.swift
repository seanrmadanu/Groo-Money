import XCTest
@testable import TenderCore

final class BudgetFundingTests: XCTestCase {
    private func funded() -> Ledger {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Checking", available: 50_000, bankAccountKey: "production:checking")]
        return ledger
    }
    private func transaction(_ id: String = "coffee", amount: Int64 = 1000, pending: Bool = false, transfer: Bool = false, currency: String = "USD", day: Date = Date()) -> BankTransaction {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"; formatter.calendar = Calendar(identifier: .gregorian); formatter.locale = Locale(identifier: "en_US_POSIX")
        return BankTransaction(id: "production:bank:" + id, accountKey: "production:checking", merchant: "Coffee", amountCents: amount, currency: currency, date: formatter.string(from: day), pending: pending, category: "FOOD_AND_DRINK", isTransfer: transfer)
    }
    func testFiveHundredMinusTwoHundredFixedCapsBudgetAtThreeHundredAtomically() throws {
        var ledger = funded()
        let rent = FixedExpense(name: "Rent", amount: 20_000)
        try ledger.saveFixedExpense(rent)
        XCTAssertEqual(ledger.available, 50_000); XCTAssertEqual(ledger.fixedReserve(), 20_000); XCTAssertEqual(ledger.budgetCapacity(), 30_000)
        var amounts = Dictionary(uniqueKeysWithValues: ledger.categories.map { ($0.id, Int64(0)) })
        amounts[ledger.categories[0].id] = 15_000
        try ledger.setMonthlyAllocations(amounts, total: 30_000)
        let before = ledger
        XCTAssertThrowsError(try ledger.setMonthlyAllocations(amounts, total: 30_001)); XCTAssertEqual(ledger, before)
        amounts[ledger.categories[0].id] = 30_001
        XCTAssertThrowsError(try ledger.setMonthlyAllocations(amounts, total: 30_000)); XCTAssertEqual(ledger, before)
        var category = ledger.categories[0]; category.limit = 30_001
        XCTAssertThrowsError(try ledger.setCategoryAllocation(category)); XCTAssertEqual(ledger, before)
    }
    func testPaidFixedExpenseIsNotReservedOrChargedTwiceAndResetsNextMonth() throws {
        var ledger = funded(); ledger.accounts[0].bankAccountKey = nil
        let rent = FixedExpense(name: "Rent", amount: 20_000); try ledger.saveFixedExpense(rent)
        try ledger.record(Expense(merchant: "Rent", amount: 5000, categoryID: ledger.categories[4].id, accountID: ledger.accounts[0].id, fixedExpenseID: rent.id))
        XCTAssertEqual(ledger.fixedReserve(), 15_000); XCTAssertEqual(ledger.budgetCapacity(), 30_000)
        try ledger.record(Expense(merchant: "Rent balance", amount: 15_000, categoryID: ledger.categories[4].id, accountID: ledger.accounts[0].id, fixedExpenseID: rent.id))
        XCTAssertEqual(ledger.available, 30_000); XCTAssertEqual(ledger.fixedReserve(), 0); XCTAssertEqual(ledger.budgetCapacity(), 30_000)
        XCTAssertEqual(ledger.spent(in: ledger.month()), 20_000); XCTAssertEqual(ledger.envelopeSpent(in: ledger.month()), 0)
        let next = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
        XCTAssertEqual(ledger.fixedReserve(at: next), 0)
    }
    func testActivityIncludesUnassignedPostedBankPurchasesAndExcludesPendingCreditsAndTransfers() throws {
        var ledger = funded()
        var unknown = transaction("unknown", amount: 700); unknown.category = "UNKNOWN"
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [transaction(), unknown, transaction("pending", pending: true), transaction("transfer", transfer: true), transaction("credit", amount: -2000), transaction("foreign", currency: "CAD")])])
        let report = SpendingSummary(entries: ledger.spendingEntries(in: ledger.month()))
        XCTAssertEqual(report.total, 1700); XCTAssertEqual(report.unassigned, 700); XCTAssertEqual(report.entries.count, 2)
        XCTAssertEqual(report.categories[ledger.categories[1].id], 1000)
        XCTAssertEqual(ledger.envelopeSpent(category: ledger.categories[1].id, in: ledger.month()), 1000)
        XCTAssertEqual(ledger.expenses.count, 0)
    }
    func testApplyingSuggestionsIsIdempotentAndDoesNotDeductBankBalance() throws {
        var ledger = funded(); let purchase = transaction()
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [purchase])])
        let balances = ledger.accounts
        XCTAssertEqual(try ledger.categorizeSuggestedPurchases(in: ledger.month()), 1)
        XCTAssertEqual(try ledger.categorizeSuggestedPurchases(in: ledger.month()), 0)
        XCTAssertEqual(ledger.accounts, balances); XCTAssertEqual(ledger.expenses.count, 1)
        XCTAssertEqual(ledger.expenses[0].categoryID, ledger.categories[1].id)
        XCTAssertEqual(ledger.spent(in: ledger.month()), 1000)
        XCTAssertEqual(SpendingSummary(entries: ledger.spendingEntries(in: ledger.month())).unassigned, 0)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [transaction(amount: 1200)])])
        XCTAssertEqual(ledger.spent(in: ledger.month()), 1200)
    }
    func testExactManualReceiptIsCountedOnceBeforeAndAfterConfirmedBankMatch() throws {
        var ledger = funded(); let purchase = transaction()
        let receipt = Expense(merchant: "COFFEE", amount: 1000, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id, date: Date())
        try ledger.record(receipt, deductFromBalance: false)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [purchase])])
        XCTAssertEqual(ledger.spent(in: ledger.month()), 1000)
        XCTAssertEqual(try ledger.categorizeSuggestedPurchases(in: ledger.month()), 1)
        XCTAssertEqual(ledger.expenses.count, 1); XCTAssertEqual(ledger.expenses[0].id, receipt.id)
        XCTAssertEqual(ledger.expenses[0].bankTransactionID, purchase.id)
        XCTAssertEqual(ledger.expenses[0].categoryID, receipt.categoryID)
        XCTAssertEqual(ledger.spent(in: ledger.month()), 1000)
    }
    func testUncertainReceiptMatchRequiresReviewAndDoesNotCreateAnotherExpense() throws {
        var ledger = funded(); let purchase = transaction()
        try ledger.record(Expense(merchant: "Different purchase", amount: 1000, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id), deductFromBalance: false)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [purchase])])
        XCTAssertEqual(try ledger.categorizeSuggestedPurchases(in: ledger.month()), 0)
        XCTAssertEqual(ledger.expenses.count, 1); XCTAssertNil(ledger.expenses[0].bankTransactionID)
    }
    func testFixedReservesRoundTripAndArchivedReservesCanBeRestored() throws {
        var ledger = funded(); let rent = FixedExpense(name: "Rent", amount: 20_000); try ledger.saveFixedExpense(rent)
        let data = try JSONEncoder.tender.encode(LedgerArchive(ledger: ledger, attachments: [:]).validated())
        var restored = try JSONDecoder.tender.decode(LedgerArchive.self, from: data).validated().ledger
        XCTAssertEqual(restored.budgetCapacity(), 30_000)
        var archived = rent; archived.archivedAt = Date()
        try restored.saveFixedExpense(archived); XCTAssertEqual(restored.budgetCapacity(), 50_000)
        try restored.saveFixedExpense(rent); XCTAssertEqual(restored.budgetCapacity(), 30_000)
        var invalid = rent; invalid.amount = -1
        XCTAssertThrowsError(try restored.saveFixedExpense(invalid)); XCTAssertEqual(restored.fixedExpenses(at: Date()).first?.amount, 20_000)
    }
    func testFixedExpenseIsSavedOnlyForItsSelectedMonth() throws {
        var ledger = funded()
        let now = Date()
        let next = Calendar.current.date(byAdding: .month, value: 1, to: now)!
        let following = Calendar.current.date(byAdding: .month, value: 2, to: now)!
        try ledger.saveFixedExpense(FixedExpense(name: "Wi-Fi", amount: 5_000), for: next)
        XCTAssertEqual(ledger.fixedReserve(at: now), 0)
        XCTAssertEqual(ledger.fixedReserve(at: next), 5_000)
        XCTAssertEqual(ledger.fixedReserve(at: following), 0)
    }
    func testLegacyFixedExpenseCanBeEditedOrArchivedForOneMonthWithItsPaymentsIntact() throws {
        var ledger = funded()
        let now = Date()
        let next = Calendar.current.date(byAdding: .month, value: 1, to: now)!
        var rent = FixedExpense(name: "Rent", amount: 20_000)
        ledger.fixedExpenses = [rent]
        try ledger.record(Expense(merchant: "Rent", amount: 5_000, categoryID: ledger.categories[4].id, accountID: ledger.accounts[0].id, fixedExpenseID: rent.id), deductFromBalance: false)
        rent.amount = 25_000
        try ledger.saveFixedExpense(rent, for: now)
        XCTAssertEqual(ledger.fixedReserve(at: now), 20_000)
        XCTAssertEqual(ledger.fixedReserve(at: next), 20_000)
        rent.archivedAt = now
        try ledger.saveFixedExpense(rent, for: now)
        XCTAssertEqual(ledger.fixedReserve(at: now), 0)
        XCTAssertEqual(ledger.fixedReserve(at: next), 20_000)
        XCTAssertEqual(ledger.spent(in: ledger.month()), 5_000)
    }
    func testLegacyOverfundedPlanStillLoadsButCannotBeIncreased() throws {
        var ledger = funded(); ledger.monthlyAllocation = 100_000
        let restored = try JSONDecoder.tender.decode(Ledger.self, from: JSONEncoder.tender.encode(ledger)).validated()
        XCTAssertEqual(restored.monthlyBudget, 100_000)
        XCTAssertThrowsError(try ledger.setMonthlyAllocations(Dictionary(uniqueKeysWithValues: ledger.categories.map { ($0.id, $0.limit) }), total: 100_001))
    }
    func testArchivedBankExpenseDoesNotReappearInActivityUntilRestored() throws {
        var ledger = funded(); let purchase = transaction()
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [purchase])])
        try ledger.recordBankPurchase(purchase, categoryID: ledger.categories[1].id)
        let id = ledger.expenses[0].id; ledger.archiveExpense(id)
        XCTAssertEqual(ledger.spent(in: ledger.month()), 0)
        try ledger.restoreExpense(id); XCTAssertEqual(ledger.spent(in: ledger.month()), 1000)
    }
    func testPostedFixedPaymentReleasesReserveWithoutDeductingImportedBalance() throws {
        var ledger = funded()
        // Current bank balance already reflects the rent payment.
        ledger.accounts[0].available = 30_000
        let rent = FixedExpense(name: "Rent", amount: 20_000); try ledger.saveFixedExpense(rent)
        let payment = transaction("rent", amount: 20_000)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [payment])])
        try ledger.recordBankPurchase(payment, categoryID: ledger.categories[4].id)
        ledger.expenses[0].fixedExpenseID = rent.id
        XCTAssertEqual(ledger.available, 30_000)
        XCTAssertEqual(ledger.fixedPaid(rent), 20_000); XCTAssertEqual(ledger.fixedReserve(), 0)
        XCTAssertEqual(ledger.budgetCapacity(), 30_000)
        XCTAssertEqual(ledger.spent(in: ledger.month()), 20_000)
        XCTAssertEqual(ledger.envelopeSpent(in: ledger.month()), 0)
    }

    func testFixedPickerCanLinkZelleWithoutCountingOtherTransfers() throws {
        var ledger = funded()
        let month = Date()
        let rent = FixedExpense(name: "Rent", amount: 64_509)
        try ledger.saveFixedExpense(rent, for: month)
        var zelle = transaction("zelle", amount: 64_509, transfer: true, day: month)
        zelle.merchant = "Zelle payment to landlord"
        zelle.category = "TRANSFER_OUT"
        let card = transaction("card", amount: 2000, transfer: true, day: month)
        let credit = transaction("credit", amount: -400, pending: true, day: month)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [zelle, card, credit])])
        let account = ledger.accounts[0]
        let payments = ledger.fixedExpensePaymentCandidates(accountID: account.id, in: month)
        XCTAssertEqual(Set(payments.keys), ["bank:" + zelle.id, "bank:" + card.id])
        XCTAssertEqual(ledger.spent(in: ledger.month(at: month)), 0)
        let payment = try XCTUnwrap(payments["bank:" + zelle.id])
        try ledger.linkFixedExpensePayment(payment, to: rent.id, in: month)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [zelle, card, credit])])
        XCTAssertEqual(ledger.fixedPaid(rent, at: month), 64_509)
        XCTAssertEqual(ledger.spent(in: ledger.month(at: month)), 64_509)
        XCTAssertEqual(ledger.envelopeSpent(in: ledger.month(at: month)), 0)
        XCTAssertEqual(ledger.accounts, [account])
        XCTAssertThrowsError(try ledger.linkFixedExpensePayment(payment, to: rent.id, in: month))
        let expense = try XCTUnwrap(ledger.expenses.first)
        try ledger.unlinkFixedBankPayment(expenseID: expense.id, transactionID: zelle.id)
        XCTAssertEqual(ledger.spent(in: ledger.month(at: month)), 0)
        XCTAssertNotNil(ledger.fixedExpensePaymentCandidates(accountID: account.id, in: month)["bank:" + zelle.id])
    }

    func testPendingFixedPaymentSettlesOnceWithPostedAmount() throws {
        var ledger = funded()
        let month = Date()
        let bill = FixedExpense(name: "Phone", amount: 1700)
        try ledger.saveFixedExpense(bill, for: month)
        let pending = transaction("pending", amount: 1700, pending: true, day: month)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [pending])])
        let account = ledger.accounts[0]
        let payment = try XCTUnwrap(ledger.fixedExpensePaymentCandidates(accountID: account.id, in: month)["bank:" + pending.id])
        try ledger.linkFixedExpensePayment(payment, to: bill.id, in: month)
        ledger = try JSONDecoder.tender.decode(Ledger.self, from: JSONEncoder.tender.encode(ledger)).validated()
        XCTAssertEqual(ledger.accounts.first?.available, account.available)
        let restoredAccounts = ledger.accounts
        let expenseID = try XCTUnwrap(ledger.expenses.first?.id)
        XCTAssertEqual(ledger.fixedPending(bill, at: month), 1700)
        XCTAssertEqual(ledger.fixedPaid(bill, at: month), 0)
        XCTAssertEqual(ledger.fixedReserve(at: month), 1700)
        XCTAssertEqual(ledger.spent(in: ledger.month(at: month)), 0)
        XCTAssertTrue(ledger.fixedExpensePaymentCandidates(accountID: account.id, in: month).isEmpty)

        var posted = transaction("posted", amount: 1681, day: month)
        posted.pendingID = pending.id
        for _ in 0..<2 { try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [posted])]) }
        XCTAssertEqual(ledger.expenses.map(\.id), [expenseID])
        XCTAssertEqual(ledger.expenses.first?.bankTransactionID, posted.id)
        XCTAssertEqual(ledger.fixedPending(bill, at: month), 0)
        XCTAssertEqual(ledger.fixedPaid(bill, at: month), 1681)
        XCTAssertEqual(ledger.fixedReserve(at: month), 19)
        XCTAssertEqual(ledger.spent(in: ledger.month(at: month)), 1681)
        XCTAssertEqual(ledger.accounts, restoredAccounts)
    }

    func testRemovedPendingPaymentDoesNotRemainLinked() throws {
        var ledger = funded()
        let month = Date()
        let bill = FixedExpense(name: "Phone", amount: 1700)
        try ledger.saveFixedExpense(bill, for: month)
        let pending = transaction("pending", amount: 1700, pending: true, day: month)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [pending])])
        let accountID = ledger.accounts[0].id
        let payment = try XCTUnwrap(ledger.fixedExpensePaymentCandidates(accountID: accountID, in: month)["bank:" + pending.id])
        try ledger.linkFixedExpensePayment(payment, to: bill.id, in: month)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [])])
        XCTAssertTrue(ledger.expenses.isEmpty)
        XCTAssertEqual(ledger.fixedPending(bill, at: month), 0)
        XCTAssertEqual(ledger.fixedReserve(at: month), 1700)
    }

    func testFixedPaymentReusesAnExactManualReceipt() throws {
        var ledger = funded()
        let month = Date()
        let bill = FixedExpense(name: "Rent", amount: 1700)
        try ledger.saveFixedExpense(bill, for: month)
        let pending = transaction("pending", amount: 1700, pending: true, day: month)
        let accountID = ledger.accounts[0].id
        let receipt = Expense(merchant: pending.merchant, amount: pending.amountCents, categoryID: ledger.categories[0].id, accountID: accountID, date: month)
        try ledger.record(receipt, deductFromBalance: false)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [pending])])
        let candidates = ledger.fixedExpensePaymentCandidates(accountID: accountID, in: month)
        XCTAssertEqual(Set(candidates.keys), ["bank:" + pending.id])
        try ledger.linkFixedExpensePayment(XCTUnwrap(candidates["bank:" + pending.id]), to: bill.id, in: month)
        XCTAssertEqual(ledger.expenses.map(\.id), [receipt.id])
        try ledger.unlinkFixedBankPayment(expenseID: receipt.id, transactionID: pending.id)
        XCTAssertEqual(ledger.expenses.map(\.id), [receipt.id])
        XCTAssertNil(ledger.expenses.first?.bankTransactionID)
        XCTAssertEqual(ledger.spent(in: ledger.month(at: month)), 1700)
    }
    func testGroceriesSuggestionTakesPriorityOverFoodAndDrinkPrimaryCategory() {
        let ledger = funded()
        var groceries = transaction(); groceries.category = "FOOD_AND_DRINK_GROCERIES"
        XCTAssertEqual(ledger.suggestedCategory(for: groceries)?.symbol, "carrot")
    }
    func testEverySpendingTotalAgreesToTheCentThroughRefreshesAndRetries() throws {
        var ledger = funded()
        let cents: [Int64] = [1, 9, 10, 99, 101, 1999, 3333, 3333, 6667, 12_345]
        var bank = cents.enumerated().map { index, amount -> BankTransaction in
            var item = transaction("posted-\(index)", amount: amount); item.merchant = "Shop \(index)"
            if index % 3 == 0 { item.category = "UNKNOWN" }
            return item
        }
        bank += [transaction("waiting", amount: 777, pending: true), transaction("moved", amount: 50_001, transfer: true), transaction("refund", amount: -1234)]
        let manual = Expense(merchant: "Farmers market", amount: 1_07, categoryID: ledger.categories[0].id, accountID: ledger.accounts[0].id, date: Date())
        try ledger.record(manual, deductFromBalance: false)
        let expected = cents.reduce(107, +)
        // Repeating the same refresh, as a retry would, changes nothing.
        for _ in 0..<3 {
            try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: bank)])
            let month = ledger.month(), report = SpendingSummary(entries: ledger.spendingEntries(in: month))
            XCTAssertEqual(report.total, expected)
            XCTAssertEqual(ledger.spent(in: month), expected)
            XCTAssertEqual(report.categories.values.reduce(0, +) + report.unassigned + report.fixed, expected)
            XCTAssertEqual(report.days.values.reduce(0, +), expected)
            XCTAssertEqual(ledger.envelopeSpent(in: month), report.envelopeTotal)
            for category in ledger.categories {
                XCTAssertEqual(ledger.envelopeSpent(category: category.id, in: month), report.categories[category.id] ?? 0)
            }
        }
        // Sorting purchases into envelopes moves them between groups and never changes the total.
        _ = try ledger.categorizeSuggestedPurchases(in: ledger.month())
        XCTAssertEqual(ledger.spent(in: ledger.month()), expected)
        // The waiting purchase counts once when it posts.
        bank.removeAll { $0.id.hasSuffix(":waiting") }; bank.append(transaction("settled", amount: 777))
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: bank)])
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: bank)])
        XCTAssertEqual(ledger.spent(in: ledger.month()), expected + 777)
    }
}
