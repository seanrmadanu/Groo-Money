import XCTest
@testable import TenderCore

final class NovaTouchTests: XCTestCase {
    func testAStillTouchIsATap() {
        XCTAssertEqual(NovaTouch.finished(x: 2, up: 3, speed: 0), .tap)
        XCTAssertEqual(NovaTouch.finished(x: 0, up: 8, speed: 900), .tap)
    }
    func testAShortSlowSwipeDoesNothing() {
        XCTAssertEqual(NovaTouch.finished(x: 0, up: 25, speed: 60), .nothing)
        XCTAssertEqual(NovaTouch.finished(x: 0, up: 39, speed: 0), .nothing)
        XCTAssertEqual(NovaTouch.finished(x: 60, up: 0, speed: 0), .nothing)
        XCTAssertEqual(NovaTouch.finished(x: 0, up: -30, speed: -500), .nothing)
    }
    func testFarOrFlickedSwipesOpenChat() {
        XCTAssertEqual(NovaTouch.finished(x: 5, up: 40, speed: 0), .chat)
        XCTAssertEqual(NovaTouch.finished(x: 0, up: 16, speed: 800), .chat)
    }
    func testTheOrbFollowsTheFingerThenResists() {
        XCTAssertEqual(NovaTouch.lift(up: 40), 40)
        XCTAssertEqual(NovaTouch.lift(up: 80), 50)
        XCTAssertEqual(NovaTouch.lift(up: -20), 0)
    }
}
