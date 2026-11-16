import XCTest
import UIKit
@testable import Tender

@MainActor
final class CardArtworkLibraryTests: XCTestCase {
    func testBundledLibraryContainsOnlyApprovedImagesThatExist() {
        let catalog = CardArtworkLibrary.catalog
        XCTAssertEqual(Set(catalog.artworks.map(\.id)).count, catalog.artworks.count)
        for artwork in catalog.artworks {
            XCTAssertTrue(artwork.permission.isApproved)
            XCTAssertNotNil(UIImage(named: artwork.assetName), artwork.assetName)
        }
    }

    func testRestoredUnknownArtworkSelectionFallsBackToStandardCard() {
        var account = Account(name: "Synthetic Checking", available: 5000)
        account.cardArtworkID = "missing-artwork-service-test"
        XCTAssertNil(CardArtworkLibrary.catalog.artwork(for: account))
    }

    func testCashAndExplicitStandardDisplayHaveNoArtwork() {
        var account = Account(name: "Synthetic Cash", available: 5000, isCash: true)
        XCTAssertTrue(CardArtworkLibrary.catalog.choices(for: account).isEmpty)
        XCTAssertNil(CardArtworkLibrary.catalog.artwork(for: account))
        account.isCash = false; account.usesStandardCardDisplay = true
        XCTAssertNil(CardArtworkLibrary.catalog.artwork(for: account))
    }
}
