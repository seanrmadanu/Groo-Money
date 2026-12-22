import XCTest
@testable import TenderCore

final class NatureCardDesignTests: XCTestCase {
    func testDesignsAreGroupedAndRoundTripTheirSavedIDs() {
        XCTAssertEqual(NatureCardDesign.Group.flowers.designs, [.hibiscus, .tulips, .dahlia])
        XCTAssertEqual(NatureCardDesign.Group.animals.designs, [.egret, .hummingbird, .swallowtail])
        XCTAssertEqual(NatureCardDesign.Group.landscapes.designs, [.mistyForest, .foggyValley, .fern])
        for design in NatureCardDesign.allCases { XCTAssertEqual(NatureCardDesign(id: design.id), design) }
        XCTAssertNil(NatureCardDesign(id: "hibiscus"))
        XCTAssertNil(NatureCardDesign(id: "nature-unknown"))
    }

    func testEachKindOfAccountHasAPictureUntilSomethingIsChosen() {
        XCTAssertEqual(NatureCardDesign.design(for: Account(name: "Bank", available: 1, bankAccountKey: "k")), .hibiscus)
        XCTAssertEqual(NatureCardDesign.design(for: Account(name: "Cash", available: 1, isCash: true)), .egret)
        XCTAssertEqual(NatureCardDesign.design(for: Account(name: "Offline", available: 1)), .mistyForest)
    }

    func testEarlierChoicesKeepTheirMeaning() {
        var account = Account(name: "Bank", available: 1, bankAccountKey: "k")
        account.usesStandardCardDisplay = true
        XCTAssertNil(NatureCardDesign.design(for: account))
        account.usesStandardCardDisplay = nil; account.cardArtworkID = "example-gold"
        XCTAssertNil(NatureCardDesign.design(for: account))
    }

    func testChoosingADesignChangesOnlyTheCardAndSurvivesSaving() throws {
        var ledger = Ledger.empty()
        ledger.accounts = [Account(name: "Cash", available: 4_600, isCash: true), Account(name: "Bank", available: 9, bankAccountKey: "k")]
        ledger.accounts[1].usesStandardCardDisplay = true
        let before = ledger
        try ledger.chooseCardDesign(.fern, accountID: ledger.accounts[0].id)
        try ledger.chooseCardDesign(.foggyValley, accountID: ledger.accounts[1].id)
        XCTAssertNil(ledger.accounts[1].usesStandardCardDisplay)
        let restored = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(restored.accounts.map { NatureCardDesign.design(for: $0) }, [.fern, .foggyValley])
        XCTAssertEqual(restored.accounts.map(\.available), before.accounts.map(\.available))
        try ledger.resetCashCardDesign(standard: true, accountID: ledger.accounts[0].id)
        XCTAssertNil(NatureCardDesign.design(for: ledger.accounts[0]))
        XCTAssertThrowsError(try ledger.resetCashCardDesign(standard: true, accountID: ledger.accounts[1].id))
        XCTAssertThrowsError(try ledger.chooseCardDesign(.fern, accountID: UUID()))
    }

    func testBankArtworkCatalogNeverClaimsANatureDesign() {
        var account = Account(name: "Bank", available: 1, bankAccountKey: "k")
        account.cardArtworkID = NatureCardDesign.tulips.id
        XCTAssertNil(CardArtworkCatalog(artworks: []).artwork(for: account))
        XCTAssertEqual(NatureCardDesign.design(for: account), .tulips)
    }
}
