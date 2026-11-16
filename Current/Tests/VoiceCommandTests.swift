import XCTest
@testable import TenderCore

final class VoiceCommandTests: XCTestCase {
    func testPurchaseParsesSpokenDollarsAndRetainsMerchant() throws {
        guard case let .purchase(amount, merchant, category, account) = try VoiceCommand.parse("I spent twelve dollars and fifty cents at Trader Joe’s for Groceries from Checking") else {
            return XCTFail("Expected a purchase draft")
        }
        XCTAssertEqual(amount, 1250)
        XCTAssertEqual(merchant, "Trader Joe’s")
        XCTAssertEqual(category, "Groceries")
        XCTAssertEqual(account, "Checking")
    }

    func testGroceryEditRejectsDuplicateNamesAndStaleReview() throws {
        var ledger = Ledger.empty()
        ledger.groceries = [GroceryItem(name: "Milk"), GroceryItem(name: "Milk")]
        let command = try VoiceCommand.parse("Change milk quantity to 3")
        XCTAssertThrowsError(try command.change(in: ledger))
        ledger.groceries.removeLast()
        let change = try command.change(in: ledger)
        ledger.groceries[0].quantity = 2
        XCTAssertThrowsError(try change.apply(to: &ledger))
        XCTAssertEqual(ledger.groceries[0].quantity, 2)
    }

    func testAddGroceryIsPlanningAndRejectsSecondSave() throws {
        var ledger = Ledger.empty()
        let change = try VoiceCommand.parse("Add 2 oat milks to groceries").change(in: ledger)
        try change.apply(to: &ledger)
        XCTAssertEqual(ledger.groceries.first?.name, "oat milks")
        XCTAssertEqual(ledger.groceries.first?.quantity, 2)
        XCTAssertTrue(ledger.expenses.isEmpty)
        XCTAssertThrowsError(try change.apply(to: &ledger))
    }

    func testEnvelopeChangeKeepsFundingRules() throws {
        var ledger = Ledger.empty()
        let now = Date()
        XCTAssertThrowsError(try VoiceCommand.parse("Set Groceries budget to 50 dollars").change(in: ledger, now: now))
        XCTAssertEqual(ledger.categories[0].limit, 0)
    }

    func testUnrecognizedAndDestructiveCommandsDoNotBecomeChanges() throws {
        XCTAssertThrowsError(try VoiceCommand.parse("Delete all my data"))
        XCTAssertThrowsError(try VoiceCommand.parse("I spent 12 at Costco and 18 at Vons"))
    }

    func testVoiceLinksPendingZelleToFixedExpense() throws {
        var ledger = Ledger.empty()
        let now = Date()
        let account = Account(name: "Checking", available: 50_000, bankAccountKey: "production:checking")
        let rent = FixedExpense(name: "Rent", amount: 30_000)
        ledger.accounts = [account]
        try ledger.saveFixedExpense(rent, for: now)
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd"
        let zelle = BankTransaction(id: "production:bank:zelle", accountKey: "production:checking",
            merchant: "Zelle to Landlord ABC123", amountCents: 30_000, currency: "USD", date: date.string(from: now),
            pending: true, category: "TRANSFER_OUT", isTransfer: true)
        try ledger.receiveBankActivity([BankActivityItem(id: "bank", transactions: [zelle])])
        let change = try VoiceCommand.parse("Link Zelle to Landlord to Rent").change(in: ledger, now: now)
        try change.apply(to: &ledger)
        XCTAssertEqual(ledger.fixedPending(rent, at: now), 30_000)
        XCTAssertEqual(ledger.fixedPaid(rent, at: now), 0)
        XCTAssertEqual(ledger.accounts[0].available, 50_000)
    }
}
