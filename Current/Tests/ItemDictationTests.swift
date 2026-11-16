import XCTest
@testable import TenderCore

final class ItemDictationTests: XCTestCase {
    func testVocabularyKeepsSavedSpellingAndBoundsHistory() {
        let names = ["LaCroix", "  Banza  ", "lacroix", "", "A\nB"] + (0..<150).map { "Item \($0)" }
        let terms = ItemDictation.vocabulary(current: "Oatly", recent: names)
        XCTAssertEqual(Array(terms.prefix(3)), ["Oatly", "LaCroix", "Banza"])
        XCTAssertEqual(terms.count, 100)
        XCTAssertFalse(terms.contains("A\nB"))
    }

    func testSavedAlternativeIsOfferedWithoutReplacingUnfamiliarName() {
        let results = ItemDictation.choices(recognized: ["Lacroix. ", "La Croix", "LaCroix", "Novel brand"], vocabulary: ["LaCroix"])
        XCTAssertEqual(results, ["LaCroix", "La Croix", "Novel brand"])
        XCTAssertEqual(ItemDictation.choices(recognized: ["At Home Coffee"], vocabulary: ["Coffee"]), ["At Home Coffee"])
    }

    func testNameDoesNotStripStoreOrTimeWords() {
        XCTAssertEqual(ItemDictation.choices(recognized: ["Good & Gather", "Sunday Riley", "Dinner at Eight"], vocabulary: []),
                       ["Good & Gather", "Sunday Riley", "Dinner at Eight"])
    }
}
