import XCTest
@testable import TenderCore

final class ScreenRefreshTests: XCTestCase {
    @MainActor
    func testMoneyAndPlannerScreensRefreshTheirPrimarySourceBeforeTheirDependencies() async {
        for (screen, expected): (ScreenRefresh, [ScreenRefresh.Source]) in [
            (.accounts, [.bank, .cloud]),
            (.planning, [.cloud, .bank]),
            (.settings, [.profile, .cloud]),
            (.subscriptionEmails, [.cloud, .email]),
            (.ledger, [.cloud])
        ] {
            var refreshed: [ScreenRefresh.Source] = []
            let failures = await screen.run { source in
                refreshed.append(source)
                return true
            }
            XCTAssertEqual(refreshed, expected)
            XCTAssertTrue(failures.isEmpty)
        }
    }

    @MainActor
    func testUnavailablePrimarySourceDoesNotPreventRefreshingDependencies() async {
        var refreshed: [ScreenRefresh.Source] = []
        let failures = await ScreenRefresh.planning.run { source in
            refreshed.append(source)
            return source != .cloud
        }
        XCTAssertEqual(refreshed, [.cloud, .bank])
        XCTAssertEqual(failures, [.cloud])
    }
}
