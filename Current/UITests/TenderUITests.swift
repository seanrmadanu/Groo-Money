import XCTest

// These tests use a separate documents directory and Keychain namespace.
// Automatic bank networking is disabled for --ui-testing.
final class TenderUITests: XCTestCase {
    var app: XCUIApplication!
    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication(); app.launchArguments = ["--ui-testing"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 15))
    }
    // Forms load rows lazily and the keyboard covers the lower screen. Scroll in short drags
    // that stop before release: a full swipe flings past a row, and the form then unloads it.
    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 2)
        var drags = 0
        while !element.isHittable && drags < 15 {
            let above = element.exists && element.frame.midY < app.frame.height * 0.25
            // Start inside the content. The navigation edge can swallow drags
            // that begin outside a Form's inset rows.
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: above ? 0.62 : 0.3))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
            drags += 1
        }
        XCTAssertTrue(element.isHittable, "Could not scroll to \(element)", file: file, line: line)
    }
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        reveal(element, file: file, line: line); element.tap()
    }
    /// Scrolls a row clear of the floating bottom bar before tapping it, as a person would.
    private func tapAboveDock(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        reveal(element, file: file, line: line)
        var drags = 0
        while element.frame.maxY > app.buttons["open-voice"].frame.minY - 8 && drags < 8 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.35)), withVelocity: .slow, thenHoldForDuration: 0.1)
            drags += 1
        }
        XCTAssertLessThan(element.frame.maxY, app.buttons["open-voice"].frame.minY, "Still behind the bottom bar", file: file, line: line)
        element.tap()
    }
    private var nova: XCUIElement { app.buttons["open-voice"] }
    private func swipeNova(up distance: CGFloat, speed: XCUIGestureVelocity = .default) {
        XCTAssertTrue(nova.waitForExistence(timeout: 5))
        let start = nova.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)), withVelocity: speed, thenHoldForDuration: 0.1)
    }
    private func waitForNova(_ value: String, file: StaticString = #filePath, line: UInt = #line) {
        let seen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: nova)
        XCTAssertEqual(XCTWaiter.wait(for: [seen], timeout: 5), .completed, "Nova says \(String(describing: nova.value))", file: file, line: line)
    }
    private func openNovaMessages() {
        swipeNova(up: 70)
        XCTAssertTrue(app.staticTexts["nova-status"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Nova"].waitForExistence(timeout: 5))
    }
    private func openShoppingFromQuickAccess() {
        let shopping = app.buttons["open-shopping"]
        if !shopping.exists {
            let explore = app.buttons["explore-tender"]
            tap(explore.exists ? explore : app.buttons["setup-quick-access"])
        }
        tap(shopping)
        XCTAssertTrue(app.navigationBars["Shopping Mode"].waitForExistence(timeout: 5))
    }
    private func openMonthlyAllocations() {
        let button = app.buttons["edit-monthly-allocations"]
        // The selection bar overlays content that XCTest sometimes calls hittable.
        // Bring the row fully above it before tapping its center.
        for _ in 0..<8 {
            if button.exists && button.frame.midY < app.frame.height * 0.72 { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.3)), withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        tap(button)
        XCTAssertTrue(app.navigationBars["Monthly allocations"].waitForExistence(timeout: 5))
    }
    private func enter(_ name: String, _ value: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields[name]; tap(field, file: file, line: line); field.typeText(value)
    }
    // Menu items can share a name with a tab bar button, such as Groceries.
    private func chooseCategory(_ name: String) {
        tap(app.buttons["Category, Choose"]); tap(app.collectionViews.buttons[name])
    }
    private var dock: XCUIElement { app.otherElements["money-dock"] }
    private func openSettings() {
        dock.buttons["Home"].tap()
        let settings = app.buttons["Settings"]
        for _ in 0..<5 {
            if settings.isHittable { break }
            if app.navigationBars.buttons.firstMatch.isHittable {
                app.navigationBars.buttons.firstMatch.tap()
            } else {
                app.swipeDown()
            }
        }
        tap(settings)
    }
    private func accounts() {
        openSettings()
        // The Settings tab keeps its navigation stack, so it may still show Accounts or an account.
        let link = app.buttons["Accounts & Cash Wallet"], list = app.navigationBars["Accounts"]
        for _ in 0..<3 {
            if list.exists { return }
            if link.waitForExistence(timeout: 2) { tap(link); XCTAssertTrue(list.waitForExistence(timeout: 5)); return }
            app.navigationBars.buttons.firstMatch.tap()
        }
        XCTFail("Could not open Accounts")
    }
    private func addAccount(_ name: String, _ balance: String) {
        tap(app.buttons["add-info-manually"])
        tap(app.buttons["continue-manual-account"])
        enter("Account name", name); enter("Available balance (USD)", balance)
        // The Accounts screen behind the sheet has its own "Add Account" button.
        tap(app.buttons["save-manual-account"])
        XCTAssertTrue(app.navigationBars["Offline Account"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["account-\(name)"].waitForExistence(timeout: 5))
    }
    private func saveScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func restart() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--preserve-test-ledger"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
    }
    private func openProfilePhoto() {
        openSettings()
        tap(app.buttons["profile-settings-header"])
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["change-profile-photo"].exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        tap(app.buttons["change-profile-photo"])
    }
    func testMonthlyEnvelopeAllocationsEditSaveCancelAndPersist() {
        accounts(); addAccount("Budget funding", "2500")
        dock.buttons["Budgets"].tap()
        let total = app.buttons["edit-monthly-allocations"]
        XCTAssertTrue(total.isEnabled)
        app.navigationBars.buttons["Edit"].tap()
        openMonthlyAllocations()
        XCTAssertTrue(app.navigationBars["Monthly allocations"].waitForExistence(timeout: 5))
        enter("monthly-budget-input", "1000")
        enter("Groceries monthly allocation in US dollars", "250")
        enter("Food & coffee monthly allocation in US dollars", "75.50")
        let draftTotal = app.descendants(matching: .any).matching(identifier: "allocation-draft-total").firstMatch
        XCTAssertTrue(draftTotal.label.contains("$1,000.00"))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "allocation-draft-assigned").firstMatch.label.contains("$325.50"))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "allocation-draft-unallocated").firstMatch.label.contains("$674.50"))
        saveScreen("Separate monthly budget and envelope allocations")
        tap(app.buttons["save-monthly-allocations"])
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertTrue(total.label.contains("$1,000.00"))
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(dock.buttons["Home"].isHittable)
        tap(app.buttons["Add category"])
        enter("Category name", "Extra budget")
        enter("Monthly allocation (USD)", "100")
        tap(app.navigationBars.buttons["Save"])
        XCTAssertTrue(total.label.contains("$1,000.00"))
        restart(); dock.buttons["Budgets"].tap()
        XCTAssertTrue(total.label.contains("$1,000.00"))
        app.navigationBars.buttons["Edit"].tap(); openMonthlyAllocations()
        enter("Shopping monthly allocation in US dollars", "1")
        XCTAssertTrue(draftTotal.label.contains("$1,000.00"))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "allocation-draft-assigned").firstMatch.label.contains("$426.50"))
        tap(app.navigationBars.buttons["Cancel"])
        XCTAssertTrue(total.label.contains("$1,000.00"))
        openMonthlyAllocations()
        let budget = app.textFields["monthly-budget-input"]
        tap(budget)
        let value = budget.value as? String ?? ""
        budget.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count) + "1200")
        tap(app.buttons["save-monthly-allocations"])
        XCTAssertTrue(total.label.contains("$1,200.00"))
        app.navigationBars.buttons["Done"].tap()
        restart(); dock.buttons["Budgets"].tap()
        XCTAssertTrue(total.label.contains("$1,200.00"))
        saveScreen("Monthly budget stays independent of added envelopes and can be changed")
    }
    func testNextMonthPlanSavesWithoutAffectingThisMonth() {
        dock.buttons["Budgets"].tap()
        let title = app.staticTexts["budget-month-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let thisMonth = title.label
        let total = app.buttons["edit-monthly-allocations"]
        let currentTotal = total.label
        let previous = app.buttons["budget-previous-month"]
        let next = app.buttons["budget-next-month"]
        let monthMenu = app.buttons["budget-month-menu"]

        XCTAssertEqual(previous.frame.midY, title.frame.midY, accuracy: 3)
        XCTAssertEqual(monthMenu.frame.midY, title.frame.midY, accuracy: 3)
        XCTAssertEqual(next.frame.midY, title.frame.midY, accuracy: 3)
        XCTAssertLessThan(title.frame.maxX, previous.frame.minX)
        XCTAssertGreaterThan(total.frame.minY, title.frame.maxY)

        tap(next)
        XCTAssertNotEqual(title.label, thisMonth)
        XCTAssertEqual(monthMenu.label, "Next month")
        openMonthlyAllocations()
        enter("monthly-budget-input", "1000")
        enter("Groceries monthly allocation in US dollars", "250")
        tap(app.buttons["save-monthly-allocations"])
        XCTAssertTrue(total.label.contains("$1,000.00"))

        tap(app.buttons["budget-previous-month"])
        XCTAssertEqual(title.label, thisMonth)
        XCTAssertEqual(total.label, currentTotal)
        restart(); dock.buttons["Budgets"].tap()
        tap(app.buttons["budget-next-month"])
        XCTAssertTrue(total.label.contains("$1,000.00"))
    }

    func testBudgetEditingReplacesNavigationAndDoneRestoresIt() {
        dock.buttons["Budgets"].tap()
        app.navigationBars.buttons["Edit"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        XCTAssertFalse(dock.buttons["Home"].isHittable)
        let category = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "budget-select-")).firstMatch
        tap(category)
        XCTAssertTrue(app.buttons["Delete"].isEnabled)
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(dock.buttons["Home"].waitForExistence(timeout: 5))
        XCTAssertTrue(dock.buttons["Home"].isHittable)
        XCTAssertFalse(app.buttons["Delete"].exists)
        saveScreen("Budgets review cards")
    }
    func testFixedExpensesCapAllocationsAndImportedSpendingAppearsInActivity() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--budget-funding-test"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        dock.buttons["Activity"].tap()
        let spent = app.descendants(matching: .any).matching(identifier: "activity-total-spent").firstMatch
        XCTAssertTrue(spent.waitForExistence(timeout: 5))
        XCTAssertTrue(spent.label.contains("$10.00"), spent.label)
        dock.buttons["Budgets"].tap()
        tap(app.buttons["edit-fixed-expenses"])
        tap(app.buttons["add-fixed-expense"])
        enter("fixed-expense-name", "Rent"); enter("fixed-expense-amount", "200")
        tap(app.buttons["save-fixed-expense"])
        let capacity = app.descendants(matching: .any).matching(identifier: "budget-capacity").firstMatch
        reveal(capacity); XCTAssertTrue(capacity.label.contains("$300.00"), capacity.label)
        saveScreen("Five hundred balance less two hundred reserved leaves three hundred")
        app.navigationBars.buttons["Edit"].tap(); openMonthlyAllocations()
        enter("monthly-budget-input", "301")
        XCTAssertFalse(app.buttons["save-monthly-allocations"].isEnabled)
        reveal(app.staticTexts["allocation-cap-warning"])
        let total = app.textFields["monthly-budget-input"]
        tap(total); total.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (total.value as? String ?? "").count) + "300")
        enter("Groceries monthly allocation in US dollars", "150")
        enter("Food & coffee monthly allocation in US dollars", "100")
        XCTAssertTrue(app.buttons["save-monthly-allocations"].isEnabled)
        saveScreen("Allocation capped at available funds with envelope amounts")
        tap(app.buttons["save-monthly-allocations"])
        app.navigationBars.buttons["Done"].tap()
        tap(app.buttons["review-monthly-payments"])
        XCTAssertTrue(app.navigationBars["Monthly Payments"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["apply-monthly-suggestions"].label.contains("1"))
        tap(app.buttons["apply-monthly-suggestions"])
        XCTAssertTrue(app.staticTexts["1 purchases categorized. Balances are unchanged."].waitForExistence(timeout: 5))
        saveScreen("Monthly bank spending categorized without another deduction")
        dock.buttons["Activity"].tap()
        XCTAssertTrue(spent.label.contains("$10.00"), spent.label)
        XCTAssertFalse(app.buttons["activity-unassigned"].exists)
        dock.buttons["Budgets"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        reveal(capacity); XCTAssertTrue(capacity.label.contains("$300.00"), capacity.label)
    }
    func testQuickAccessClearsBothBottomBars() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--reset-quick-access-setup"]
        app.launch()
        XCTAssertTrue(dock.waitForExistence(timeout: 10))
        let setup = app.buttons["setup-quick-access"]
        let bottom = dock
        for expected in ["Off", "On, listening"] {
            waitForNova(expected)
            for _ in 0..<8 {
                if setup.isHittable && setup.frame.maxY + 28 <= bottom.frame.minY { break }
                app.swipeUp()
            }
            XCTAssertTrue(setup.isHittable)
            XCTAssertGreaterThanOrEqual(bottom.frame.minY - setup.frame.maxY, 28)
            nova.tap()
        }
        waitForNova("Off")
    }

    func testNovaTapTurnsVoiceOnAndOffWithoutLeavingTheTab() {
        tap(dock.buttons["Budgets"])
        XCTAssertTrue(app.navigationBars["Budgets"].waitForExistence(timeout: 5))
        waitForNova("Off")
        nova.tap(); waitForNova("On, listening")
        XCTAssertFalse(app.navigationBars["Nova"].exists)
        XCTAssertTrue(dock.buttons["Budgets"].isSelected)
        for name in ["Home", "Budgets", "Groceries", "Activity"] { XCTAssertTrue(dock.buttons[name].isHittable, name) }
        saveScreen("Nova listening in the menu bar")
        nova.tap(); waitForNova("Off")
        XCTAssertTrue(app.navigationBars["Budgets"].exists)
    }
    func testTabsWorkWhileNovaIsOn() {
        nova.tap(); waitForNova("On, listening")
        for name in ["Budgets", "Groceries", "Activity", "Home"] {
            dock.buttons[name].tap()
            XCTAssertTrue(dock.buttons[name].isSelected, name); waitForNova("On, listening")
        }
        nova.tap(); waitForNova("Off")
        XCTAssertTrue(dock.buttons["Home"].isSelected)
    }
    func testNovaTurnsItselfOffWhenNobodySpeaks() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--nova-silence-test"]; app.launch()
        XCTAssertTrue(nova.waitForExistence(timeout: 15))
        nova.tap()
        XCTAssertTrue(app.staticTexts["I didn’t hear a request. Tap Nova to try again."].waitForExistence(timeout: 10))
        waitForNova("Off")
    }
    func testSwipingUpOnNovaOpensChatAndClosingRestoresNova() {
        tap(dock.buttons["Budgets"])
        swipeNova(up: 70)
        XCTAssertTrue(app.navigationBars["Nova"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Ready"].exists, "A swipe must not also turn voice on.")
        saveScreen("Nova chat from a swipe")
        tap(app.buttons["Mute replies"].exists ? app.buttons["Mute replies"] : app.buttons["Unmute replies"])
        tap(app.buttons["nova-chat-close"])
        XCTAssertTrue(app.navigationBars["Nova"].waitForNonExistence(timeout: 5))
        waitForNova("Off")
        XCTAssertTrue(dock.buttons["Budgets"].isSelected)
        // With voice on, the same request carries on in the chat and after it.
        nova.tap(); waitForNova("On, listening")
        swipeNova(up: 70)
        XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 5))
        tap(app.buttons["nova-chat-close"])
        XCTAssertTrue(app.navigationBars["Nova"].waitForNonExistence(timeout: 5))
        waitForNova("On, listening")
        nova.tap(); waitForNova("Off")
    }
    func testAShortSwipeOnNovaSpringsBack() {
        let place = nova.frame
        swipeNova(up: 26, speed: .slow)
        XCTAssertFalse(app.navigationBars["Nova"].waitForExistence(timeout: 1))
        waitForNova("Off")
        XCTAssertEqual(nova.frame, place)
    }
    func testHoldingNovaOffersChat() {
        nova.press(forDuration: 0.9)
        let open = app.buttons["Open chat"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5)); open.tap()
        XCTAssertTrue(app.navigationBars["Nova"].waitForExistence(timeout: 5))
        tap(app.buttons["nova-chat-close"]); waitForNova("Off")
    }

    func testNovaWakeShowsListeningAndCloses() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--nova-wake-test"]
        app.launch()
        openSettings()
        tap(app.buttons["nova-settings"])
        tap(app.buttons["try-nova"])
        XCTAssertTrue(app.navigationBars["Nova"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Nova is listening"].waitForExistence(timeout: 5))
        saveScreen("Nova listening screen")
        tap(app.buttons["Stop Listening"])
        XCTAssertTrue(app.staticTexts["Nova is listening"].waitForNonExistence(timeout: 5))
        tap(app.navigationBars["Nova"].buttons["Close"])
        XCTAssertTrue(app.navigationBars["Hey Nova"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Nova is listening"].exists)
    }

    func testVoiceModeReviewsAndSavesGroceryCommand() {
        openNovaMessages()
        let assistant = app.navigationBars["Nova"]
        XCTAssertTrue(assistant.waitForExistence(timeout: 5))
        tap(app.buttons["Add two oat milks to groceries"])
        tap(app.buttons["voice-review"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "oat milks")).firstMatch.exists)
        saveScreen("Nova change review")
        tap(app.buttons["voice-save"])
        XCTAssertTrue(app.staticTexts["voice-feedback"].waitForExistence(timeout: 5))
        tap(app.buttons["nova-chat-close"])
        dock.buttons["Groceries"].tap()
        XCTAssertTrue(app.staticTexts["oat milks"].waitForExistence(timeout: 5))
    }

    func testNovaRecognitionFailureKeepsPartialRequestForReview() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--nova-partial-error-test"]
        app.launch()
        openNovaMessages()
        tap(app.buttons["Speak"])
        XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 5))
        tap(app.buttons["Stop Listening"])
        XCTAssertTrue(app.staticTexts["nova-audio-feedback"].waitForExistence(timeout: 5))
        let composer = app.descendants(matching: .any)["voice-transcript"]
        XCTAssertEqual(composer.value as? String, "Add two oat milks to groceries")
        XCTAssertFalse(app.buttons["voice-save"].exists)
        XCTAssertFalse(app.staticTexts["voice-feedback"].exists)
        tap(app.buttons["voice-review"])
        XCTAssertTrue(app.buttons["voice-save"].waitForExistence(timeout: 5))
    }

    func testNovaQueryFollowUpAndAudioControls() {
        openNovaMessages()
        XCTAssertTrue(app.navigationBars["Nova"].waitForExistence(timeout: 5))
        tap(app.buttons["Spending this month"])
        tap(app.buttons["voice-review"])
        let firstReply = app.staticTexts["voice-feedback"]
        XCTAssertTrue(firstReply.waitForExistence(timeout: 5))
        let firstAnswer = firstReply.label
        let composer = app.descendants(matching: .any)["voice-transcript"]
        tap(composer)
        composer.typeText("What about last month?")
        tap(app.buttons["voice-review"])
        XCTAssertTrue(app.staticTexts["What about last month?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["voice-feedback"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Ready"].exists)
        XCTAssertNotEqual(app.staticTexts["voice-feedback"].label, firstAnswer)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "What about last month?")).count, 1)
        tap(app.buttons["Replay reply"])
        XCTAssertTrue(app.staticTexts["Speaking"].waitForExistence(timeout: 5))
        tap(app.buttons["Mute replies"])
        XCTAssertTrue(app.staticTexts["Ready"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Unmute replies"].exists)
    }

    func testNovaShortcutEditingAndCancelLeaveGroceriesUnchanged() throws {
        openNovaMessages()
        tap(app.buttons["nova-settings-menu"])
        tap(app.buttons["Session shortcuts"])
        enter("Shortcut phrase", "weekly list")
        enter("Request", "Add two oat milks to groceries")
        tap(app.buttons["Save Shortcut"])
        tap(app.buttons["nova-edit-shortcut-weekly list"])
        let request = app.textFields["Request"]
        tap(request)
        request.typeText("?")
        let edited = try XCTUnwrap(request.value as? String)
        XCTAssertTrue(edited.contains("?"))
        tap(app.buttons["Save Shortcut"])
        tap(app.buttons["nova-edit-shortcut-weekly list"])
        XCTAssertEqual(request.value as? String, edited)
        tap(app.buttons["nova-shortcut-delete"])
        XCTAssertFalse(app.buttons["nova-edit-shortcut-weekly list"].exists)
        tap(app.buttons["Done"])

        tap(app.buttons["Add two oat milks to groceries"])
        tap(app.buttons["voice-review"])
        XCTAssertTrue(app.buttons["voice-save"].waitForExistence(timeout: 5))
        tap(app.buttons["Cancel Change"])
        XCTAssertFalse(app.buttons["voice-save"].exists)
        XCTAssertTrue(app.staticTexts["voice-feedback"].waitForExistence(timeout: 5))
        tap(app.buttons["nova-chat-close"])
        dock.buttons["Groceries"].tap()
        XCTAssertFalse(app.staticTexts["oat milks"].exists)
    }

    func testNovaRestoresInteractionAfterNativeHandoffAndClearsChat() {
        openNovaMessages()
        let composer = app.descendants(matching: .any)["voice-transcript"]
        tap(composer)
        composer.typeText("Open subscriptions")
        tap(app.buttons["voice-review"])
        let destination = app.navigationBars["Subscriptions"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        tap(destination.buttons.firstMatch)
        XCTAssertTrue(app.navigationBars["Nova"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Open subscriptions"].exists)
        tap(app.buttons["Speak"])
        XCTAssertTrue(app.staticTexts["Listening"].waitForExistence(timeout: 5))
        tap(app.buttons["nova-settings-menu"])
        tap(app.buttons["Clear Chat"])
        XCTAssertTrue(app.staticTexts["Ready"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Open subscriptions"].exists)
        XCTAssertTrue(app.buttons["Account balances"].exists)
    }

    func testShoppingItemDictationUsesAnEditableName() {
        openShoppingFromQuickAccess()
        tap(app.buttons["Dictate item name"])
        let nav = app.navigationBars["Dictate Item Name"]
        XCTAssertTrue(nav.waitForExistence(timeout: 5))
        XCTAssertFalse(nav.buttons["Use Name"].isEnabled)
        let label = app.descendants(matching: .any).matching(identifier: "dictated-item-name").firstMatch
        tap(label)
        label.typeText("LaCroix")
        saveScreen("Item name review")
        tap(nav.buttons["Use Name"])
        let item = app.descendants(matching: .any).matching(identifier: "shopping-item-name").firstMatch
        XCTAssertEqual(item.value as? String, "LaCroix")
    }

    func testQuickAccessSetupPersistsAndExploreOpensShopping() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--reset-quick-access-setup"]
        app.launch()
        tap(app.buttons["setup-quick-access"])
        XCTAssertTrue(app.navigationBars["Quick Actions Shortcut"].waitForExistence(timeout: 5))
        tap(app.buttons["complete-quick-access-setup"])
        XCTAssertTrue(app.staticTexts["quick-access-complete"].waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        tap(app.buttons["explore-tender"])
        XCTAssertTrue(app.navigationBars["Explore Groo Money"].waitForExistence(timeout: 5))
        tap(app.buttons["open-shopping"])
        XCTAssertTrue(app.navigationBars["Shopping Mode"].waitForExistence(timeout: 5))
    }

    func testFixedExpensePickerSavesPendingAndTransferPayments() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--budget-funding-test"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        dock.buttons["Budgets"].tap()
        tap(app.buttons["edit-fixed-expenses"])
        tap(app.buttons["add-fixed-expense"])
        enter("fixed-expense-name", "Rent"); enter("fixed-expense-amount", "200")
        tap(app.buttons["save-fixed-expense"])
        tap(app.buttons.containing(.staticText, identifier: "Rent").firstMatch)
        tap(app.buttons["Checking"])
        let nav = app.navigationBars["Transactions"]
        XCTAssertTrue(nav.waitForExistence(timeout: 5))
        let pending = app.buttons["select-payment-bank:production:funding-item:pending"]
        let transfer = app.buttons["select-payment-bank:production:funding-item:transfer"]
        XCTAssertFalse(nav.buttons["Save"].isEnabled)
        XCTAssertTrue(pending.isEnabled)
        tap(pending)
        XCTAssertTrue(transfer.isEnabled)
        tap(transfer)
        tap(nav.buttons["Save"])
        XCTAssertTrue(app.navigationBars["Fixed Expense"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Pending payments", "$15.00")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Payments recorded", "$100.00")).firstMatch.exists)
    }

    func testEmailSignupUsesNameForProfileWithoutSeparateNamingStep() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--signup-ui-test"]; app.launch()
        tap(app.buttons["Continue with email"])
        tap(app.segmentedControls.buttons["Create Account"])
        enter("Email", "signup-fixture@example.invalid")
        tap(app.secureTextFields["Password"]); app.secureTextFields["Password"].typeText("test-password-only")
        XCTAssertFalse(app.buttons["email-auth-submit"].isEnabled)
        enter("signup-full-name", "Taylor Example")
        XCTAssertTrue(app.buttons["email-auth-submit"].isEnabled)
        tap(app.buttons["email-auth-submit"])
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 15))
        openSettings()
        XCTAssertTrue(app.staticTexts["profile-display-name"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["profile-display-name"].label, "Taylor Example")
        saveScreen("Signup name supplies profile identity")
    }
    /// Connects the way someone on a computer does. The made-up computer types the code after a moment.
    private func connectAI(_ provider: String = "claude") {
        tap(app.buttons["ai-get-code"]); tap(app.buttons["ai-get-code-" + provider])
        XCTAssertTrue(app.buttons["ai-show-code"].waitForExistence(timeout: 5)); app.buttons["ai-show-code"].tap()
        XCTAssertTrue(app.staticTexts["Allowed"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["ai-copy-eggs"].exists, "People get a message to test with")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Stop Sharing with All AI"].waitForExistence(timeout: 8) || app.buttons["ai-get-code"].exists)
    }
    func testAIConnectionStepsShowACodeAndDisconnect() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--ai-connections-test"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        openSettings(); tap(app.buttons["ai-connections-settings"])
        for provider in ["claude", "chatgpt"] {
            tap(app.buttons["ai-connect-" + provider])
            XCTAssertTrue(app.buttons["ai-open-" + provider].waitForExistence(timeout: 5))
            saveScreen("Connect \(provider) steps"); app.buttons["Cancel"].tap()
        }
        tap(app.buttons["ai-get-code"]); tap(app.buttons["ai-get-code-chatgpt"])
        XCTAssertTrue(app.staticTexts["Let ChatGPT use your budget?"].waitForExistence(timeout: 5), "People see what is shared before a code")
        XCTAssertFalse(app.staticTexts["ai-code"].exists)
        saveScreen("Before the code"); app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["ai-connect-chatgpt"].waitForExistence(timeout: 5), "Cancel connects nothing")
        tap(app.buttons["ai-get-code"]); tap(app.buttons["ai-get-code-chatgpt"])
        tap(app.buttons["ai-show-code"])
        XCTAssertTrue(app.staticTexts["ai-code"].waitForExistence(timeout: 5))
        saveScreen("Code for ChatGPT")
        XCTAssertTrue(app.staticTexts["Allowed"].waitForExistence(timeout: 15)); app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["ai-connected-chatgpt"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["ai-connect-chatgpt"].exists, "A connected AI never says Connect")
        saveScreen("ChatGPT connected")
        tap(app.buttons["ai-connected-chatgpt"]); tap(app.buttons["ai-disconnect-chatgpt"])
        app.buttons.matching(NSPredicate(format: "label == 'Disconnect' AND identifier != 'ai-disconnect-chatgpt'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["ai-connect-chatgpt"].waitForExistence(timeout: 5))
    }
    func testAnUnconfirmedAppStillNeedsAllowOnThePhone() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--ai-connections-test", "--ai-unconfirmed-test"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        openSettings(); tap(app.buttons["ai-connections-settings"])
        tap(app.buttons["ai-get-code"]); tap(app.buttons["ai-get-code-chatgpt"]); tap(app.buttons["ai-show-code"])
        XCTAssertTrue(app.buttons["ai-allow"].waitForExistence(timeout: 15))
        app.buttons["Don’t Allow"].tap()
        XCTAssertTrue(app.buttons["ai-connect-chatgpt"].waitForExistence(timeout: 5), "Saying no connects nothing")
    }
    func testAIConnectionsAreOptInAndSourcesSurviveNormalEditingAndDeletion() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--ai-connections-test"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        accounts(); addAccount("AI test checking", "500")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["ai-connections-settings"])
        XCTAssertTrue(app.buttons["ai-connect-claude"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["ai-stop-all"].exists, "Nothing is shared before Allow")
        connectAI()
        XCTAssertTrue(app.buttons["ai-connected-claude"].waitForExistence(timeout: 5))
        tap(app.buttons["ai-fixture-purchase"])
        tap(app.buttons["ai-fixture-fixed"])
        dock.buttons["Budgets"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "assistant-source-claude").firstMatch.waitForExistence(timeout: 5))
        saveScreen("Claude fixed expense source badge")
        dock.buttons["Home"].tap()
        tap(app.buttons["show-all-bank-transactions"])
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "assistant-source-chatgpt").firstMatch.waitForExistence(timeout: 5))
        saveScreen("ChatGPT purchase source badge")
        tap(app.buttons.containing(.staticText, identifier: "AI fixture lunch").firstMatch)
        tap(app.buttons["edit-manual-purchase"])
        let merchant = app.textFields["edit-expense-merchant"]
        tap(merchant); merchant.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 100) + "Corrected AI lunch")
        let amount = app.textFields["edit-expense-amount"]
        tap(amount); amount.typeText("15")
        tap(app.buttons["save-edited-purchase"])
        XCTAssertTrue(app.staticTexts["Corrected AI lunch"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "assistant-source-chatgpt").firstMatch.exists)
        saveScreen("AI purchase uses normal editing controls and retains attribution")
        tap(app.buttons["Delete Expense"])
        tap(app.buttons.matching(identifier: "confirm-archive-expense").firstMatch)
        XCTAssertTrue(app.navigationBars["Transactions"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Corrected AI lunch"].exists)
    }
    func testCloudSyncAutomaticallyRetriesTimedOutUpload() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--ai-connections-test", "--ai-timeout-test"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        openSettings()
        tap(app.buttons["ai-connections-settings"])
        connectAI()
        accounts(); addAccount("Retry checking", "500")
        dock.buttons["Home"].tap()
        let warning = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Cloud sync")).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue(warning.waitForNonExistence(timeout: 12), "Money App should recover without a sync button tap.")
    }
    func testAIChangesProfileRemindersAndGroceriesAndOpensSettingsOnce() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--ai-connections-test"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        accounts(); addAccount("AI test checking", "500")
        app.navigationBars.buttons.firstMatch.tap(); tap(app.buttons["ai-connections-settings"])
        connectAI()
        tap(app.buttons["ai-fixture-app-settings"])
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Taylor AI"].exists)
        dock.buttons["Groceries"].tap()
        XCTAssertTrue(app.staticTexts["AI fixture milk"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "assistant-source-chatgpt").firstMatch.exists)
        saveScreen("AI grocery source and synced profile settings")
        openSettings(); app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Bank Updates & Reminders"])
        XCTAssertEqual(app.switches["app-reminders-enabled"].value as? String, "0")
        saveScreen("AI reminder setting uses normal Settings control")
    }
    func testCloudConflictTurningOffRemindersClearsScheduledNotifications() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--ai-connections-test", "--ai-reminder-test"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        accounts(); addAccount("AI checking", "500")
        app.navigationBars.buttons.firstMatch.tap(); tap(app.buttons["ai-connections-settings"])
        connectAI()
        tap(app.buttons["ai-fixture-reminder-conflict"])
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(app.buttons["ai-keep-online"].waitForExistence(timeout: 5))
        waitForPendingReminders(1)
        tap(app.buttons["ai-keep-online"])
        saveScreen("Choose which budget to keep")
        app.buttons.matching(identifier: "ai-confirm-keep").firstMatch.tap()
        XCTAssertTrue(app.buttons["ai-keep-online"].waitForNonExistence(timeout: 8))
        waitForPendingReminders(0)
    }
    /// The count is read once per tap, and iOS updates its list in the background.
    private func waitForPendingReminders(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<5 {
            tap(app.buttons["ai-check-pending-reminders"], file: file, line: line)
            if app.staticTexts["\(count) scheduled test reminders"].waitForExistence(timeout: 2) { return }
        }
        XCTFail("Expected \(count) pending, saw \(app.staticTexts["ai-pending-count"].label)", file: file, line: line)
    }
    func testExpensePaidFromOpensOfflineAccountNotice() {
        tap(app.buttons["Record Purchase"])
        XCTAssertFalse(app.switches["Paid with cash"].exists)
        tap(app.buttons["expense-paid-from"])
        tap(app.buttons["Add account…"])
        XCTAssertTrue(app.navigationBars["Accounts"].waitForExistence(timeout: 5))
        tap(app.buttons["add-info-manually"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "does not connect to a bank or sync balances or transactions")).firstMatch.waitForExistence(timeout: 5))
        saveScreen("Offline account notice from Paid from")
    }
    func testArchiveEnvelopeAndRestoreFromSettings() {
        dock.buttons["Budgets"].tap()
        app.navigationBars.buttons["Edit"].tap()
        let category = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "budget-select-")).firstMatch
        tap(category)
        tap(app.buttons["Delete"])
        XCTAssertTrue(app.buttons["confirm-delete-envelopes"].waitForExistence(timeout: 5))
        saveScreen("Envelope anchored archive confirmation")
        tap(app.buttons["confirm-delete-envelopes"])
        openSettings()
        tap(app.buttons["Archive"])
        XCTAssertTrue(app.navigationBars["Archive"].waitForExistence(timeout: 5))
        tap(app.buttons["Restore"].firstMatch)
        XCTAssertTrue(app.staticTexts["archive-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Restore"].exists)
    }
    func testHomeSubscriptionsAndTransactionDateMenu() {
        saveScreen("Home transactions and subscriptions switch")
        tap(app.segmentedControls.buttons["Subscriptions"])
        tap(app.buttons["Show all possible subscriptions"])
        XCTAssertTrue(app.navigationBars["Possible subscriptions"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.segmentedControls.buttons["Transactions"])
        XCTAssertFalse(app.staticTexts["This month"].exists)
        tap(app.buttons["show-all-bank-transactions"])
        tap(app.buttons["Date range"])
        tap(app.buttons["Custom dates"])
        XCTAssertTrue(app.navigationBars["Transaction dates"].waitForExistence(timeout: 5))
        tap(app.buttons["Apply"])
        XCTAssertTrue(app.navigationBars["Transactions"].waitForExistence(timeout: 5))
        saveScreen("Transactions date range")
    }
    func testHomeBankActivityOpensFullHistory() {
        XCTAssertFalse(app.staticTexts["YOUR EVERYDAY LEDGER"].exists)
        XCTAssertFalse(app.staticTexts["A little more intentional."].exists)
        tap(app.buttons["show-all-bank-transactions"])
        XCTAssertTrue(app.navigationBars["Transactions"].waitForExistence(timeout: 5))
        saveScreen("Bank activity history")
    }
    func testSlowStorageShowsLoadingScreenBeforeLedgerIsReady() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--slow-ledger-load"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Loading balances"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.staticTexts["Last updated"].exists)
        XCTAssertFalse(app.buttons["Record Purchase"].exists, "Editing must wait for the saved ledger.")
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Loading balances"].exists)
    }
    func testManualExplanationCanGoBackOrContinueAndCashPersists() {
        accounts()
        XCTAssertFalse(app.staticTexts["No bank connection needed"].exists)
        XCTAssertTrue(app.buttons["import-bank-plaid"].exists)
        saveScreen("Accounts options")
        tap(app.buttons["add-info-manually"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "You’re responsible for updating purchases and balances")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["explanation-connect-plaid"].exists)
        saveScreen("Manual account explanation")
        tap(app.buttons["Go Back"])
        XCTAssertFalse(app.buttons["continue-manual-account"].exists)
        addAccount("Manual Checking", "123.45")
        XCTAssertFalse(app.textFields["cash-on-hand"].exists)
        tap(app.buttons["add-cash"])
        let field = app.textFields["cash-on-hand"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("42.50")
        tap(app.buttons["save-cash"])
        let balance = app.buttons["cash-balance-Cash"]
        reveal(balance)
        XCTAssertEqual(balance.value as? String, "$42.50")
        restart(); accounts()
        XCTAssertFalse(app.buttons["add-cash"].exists)
        tap(balance)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "42.50")
        field.typeText("1.00")
        tap(app.navigationBars.buttons["Cancel"])
        reveal(balance)
        XCTAssertEqual(balance.value as? String, "$42.50")
        tap(balance)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("30.00")
        tap(app.buttons["save-cash"])
        reveal(app.buttons["account-Cash"])
        XCTAssertEqual(app.buttons.matching(identifier: "account-Cash").count, 1)
        reveal(app.staticTexts["Total available, $153.45"])
        saveScreen("Cash saved without duplicate account")
    }
    func testManualExplanationCanSwitchToPlaid() {
        accounts(); tap(app.buttons["add-info-manually"])
        tap(app.buttons["explanation-connect-plaid"])
        XCTAssertTrue(app.navigationBars["Import Bank Account"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["continue-manual-account"].exists)
    }
    func testBankTransactionNotePersistsWithoutExpense() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--bank-import-test"]; app.launch()
        accounts(); tap(app.buttons["import-bank-plaid"])
        XCTAssertTrue(app.buttons["account-Test Bank · Checking · ··1234"].waitForExistence(timeout: 15))
        dock.buttons["Home"].tap()
        tap(app.buttons["show-all-bank-transactions"])
        let purchase = app.buttons["bank-transaction-production:fixture-item:purchase"]
        tap(purchase)
        let note = app.descendants(matching: .any).matching(identifier: "bank-transaction-note").firstMatch
        tap(note); note.typeText("Lunch with Alex")
        tap(app.buttons["Save Note"])
        XCTAssertTrue(app.staticTexts["Note saved."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Attach Receipt PDF or Image"].exists)
        app.navigationBars.buttons["Done"].tap()
        tap(purchase)
        XCTAssertEqual(note.value as? String, "Lunch with Alex")
        XCTAssertFalse(app.staticTexts["This bank purchase is already matched to your recorded expenses."].exists)
        saveScreen("Bank transaction receipts and notes")
    }
    func testPlaidAutomaticallyImportsAndSavedBalanceSurvivesOfflineRelaunch() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--bank-import-test"]; app.launch()
        accounts()
        tap(app.buttons["import-bank-plaid"])
        let imported = app.buttons["account-Test Bank · Checking · ··1234"]
        XCTAssertTrue(imported.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Check Connection"].exists)
        XCTAssertFalse(app.buttons["Load Cached Balances"].exists)
        XCTAssertFalse(app.navigationBars["Import Bank Account"].exists)
        reveal(imported); saveScreen("Automatically imported bank account")
        tap(imported)
        XCTAssertTrue(app.staticTexts["Available balance, $123.45"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Update Balance"].exists)
        app.terminate(); app.launchArguments = ["--ui-testing", "--preserve-test-ledger", "--offline-bank"]; app.launch()
        XCTAssertTrue(app.staticTexts["bank-offline-warning"].waitForExistence(timeout: 10))
        saveScreen("Offline Home with saved bank balance")
        accounts(); reveal(imported)
        XCTAssertEqual(app.buttons.matching(identifier: "account-Test Bank · Checking · ··1234").count, 1)
        XCTAssertTrue(app.staticTexts["bank-offline-warning"].exists)
        saveScreen("Offline Accounts retains last bank update")
        tap(imported)
        XCTAssertTrue(app.staticTexts["Available balance, $123.45"].waitForExistence(timeout: 5))
    }
    func testAccountsPersistSeparately() {
        accounts(); addAccount("Checking", "100.00"); addAccount("Savings", "200.00")
        restart(); accounts()
        XCTAssertTrue(app.buttons["account-Checking"].exists)
        XCTAssertTrue(app.buttons["account-Savings"].exists)
        XCTAssertTrue(app.staticTexts["Total available, $300.00"].exists)
    }
    func testPurchaseUsesSelectedAccount() {
        accounts(); addAccount("Checking", "100.00"); addAccount("Savings", "200.00")
        tap(app.buttons["account-Savings"]); tap(app.buttons["Add Purchase"])
        enter("Merchant or description", "Market"); enter("Amount (USD)", "25.00")
        chooseCategory("Groceries")
        tap(app.navigationBars.buttons["Save"])
        XCTAssertTrue(app.staticTexts["Available balance, $175.00"].waitForExistence(timeout: 5))
        restart(); accounts(); tap(app.buttons["account-Checking"])
        XCTAssertTrue(app.staticTexts["Available balance, $100.00"].waitForExistence(timeout: 5))
    }
    func testLegacyLedgerIsPreservedInsteadOfReset() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--legacy-reset-test"]; app.launch()
        accounts(); XCTAssertTrue(app.buttons["account-Everyday checking"].waitForExistence(timeout: 10))
        restart(); accounts(); XCTAssertTrue(app.buttons["account-Everyday checking"].exists)
    }
    func testReportsAreTheActivityScreen() {
        dock.buttons["Activity"].tap()
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.segmentedControls.buttons["Expenses"].exists)
        XCTAssertFalse(app.segmentedControls.buttons["Recurring"].exists)
        XCTAssertTrue(app.staticTexts["TOTAL SPENT"].exists)
        saveScreen("Activity monthly statistics")
        tap(app.segmentedControls.buttons["Last 7 days"])
        XCTAssertTrue(app.staticTexts["Daily spending · USD"].exists)
        saveScreen("Activity weekly statistics")
    }
    func testSettingsShowsWhatIsOnAndKeepsEveryPage() {
        openSettings()
        XCTAssertEqual(app.buttons["Bank Updates & Reminders"].value as? String, "On")
        saveScreen("Settings top")
        tap(app.buttons["Bank Updates & Reminders"])
        tap(app.switches["app-reminders-enabled"].switches.firstMatch)
        saveScreen("Reminders page")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(app.buttons["Bank Updates & Reminders"].value as? String, "Off")
        let pages = [("Accounts & Cash Wallet", "Accounts"), ("Subscription Emails", "Subscription Emails"), ("nova-settings", "Hey Nova"),
                     ("ai-connections-settings", "AI Connections"), ("Quick Actions Shortcut", "Quick Actions Shortcut"),
                     ("Archive", "Archive"), ("Backup & Restore", "Backup & Restore"), ("Privacy & Delete Data", "Privacy & Delete Data")]
        for (row, title) in pages {
            tapAboveDock(app.buttons[row])
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)
            saveScreen("Settings page " + title)
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        }
        reveal(app.buttons["sign-out"]); saveScreen("Settings bottom")
    }
    func testEachDeleteChoiceAsksFirstAndCancelKeepsData() {
        accounts(); addAccount("Keep me", "50.00")
        app.navigationBars.buttons.firstMatch.tap()
        tapAboveDock(app.buttons["Privacy & Delete Data"])
        for (row, question) in [("wipe-bank-information", "bank"), ("delete-all-data", "Delete all"), ("reset-app", "Reset")] {
            tapAboveDock(app.buttons[row])
            XCTAssertTrue(app.buttons["Delete Without a Backup"].waitForExistence(timeout: 5), row)
            // Without saved bank settings, the question warns about old bank access instead.
            let asked = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", question, "Old remote bank access")).firstMatch
            XCTAssertTrue(asked.exists, row)
            saveScreen("Confirm " + row)
            let cancel = app.buttons["Cancel"].firstMatch
            if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap() }
            XCTAssertTrue(app.buttons["Delete Without a Backup"].waitForNonExistence(timeout: 5))
        }
        restart(); accounts()
        XCTAssertTrue(app.buttons["account-Keep me"].waitForExistence(timeout: 5))
    }
    func testNewPersonSeesTheTourOnceAndCanReplayIt() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--app-tour-test"]; app.launch()
        let title = app.staticTexts["tour-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        for step in ["Welcome to Groo Money", "Plan with envelopes", "Know the price before you pay", "See where it went", "Ask Nova", "Connect your accounts"] {
            expectation(for: NSPredicate(format: "label == %@", step), evaluatedWith: title); waitForExpectations(timeout: 5)
            saveScreen("Tour: " + step)
            app.buttons["tour-next"].tap()
        }
        expectation(for: NSPredicate(format: "label == %@", "Get a heads-up before bills"), evaluatedWith: title); waitForExpectations(timeout: 5)
        saveScreen("Tour: reminders")
        app.buttons["tour-done"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Record Purchase"].isHittable)

        openSettings()
        tap(app.buttons["start-app-tour"])
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        app.buttons["tour-skip"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Record Purchase"].isHittable, "Leaving the tour returns Home")
    }
    func testTheTourStaysAwayWhenNobodyIsNew() {
        XCTAssertFalse(app.staticTexts["tour-title"].waitForExistence(timeout: 2))
    }
    func testSettingsPreviewsAndDismissesLoadingScreen() {
        openSettings()
        tap(app.buttons["preview-loading-screen"])
        let loading = app.staticTexts["Loading balances"]
        XCTAssertTrue(loading.waitForExistence(timeout: 5), app.debugDescription)
        saveScreen("Loading screen preview")
        tap(app.buttons["dismiss-loading-preview"])
        XCTAssertTrue(loading.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Settings"].exists)
    }

    func testSettingsProfileIdentityNameAndPhotoRoute() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--profile-settings-test"]; app.launch()
        openSettings()
        XCTAssertEqual(app.staticTexts["profile-display-name"].label, "Test Member")
        XCTAssertEqual(app.staticTexts["profile-member-since"].label, "Member since 2021")
        XCTAssertFalse(app.staticTexts["Personal edition · USD"].exists)
        tap(app.buttons["profile-settings-header"])
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        tap(app.buttons["edit-profile-name"])
        enter("Your name", " Updated")
        tap(app.buttons["save-profile-name"])
        XCTAssertEqual(app.staticTexts["profile-display-name"].label, "Test Member Updated")
        tap(app.buttons["change-profile-photo"])
        XCTAssertTrue(app.buttons["profile-choose-photo"].waitForExistence(timeout: 5))
        dock.buttons["Home"].tap()
        XCTAssertFalse(app.buttons["profile-photo-button"].exists)
        XCTAssertTrue(app.buttons["Settings"].exists)
        app.terminate(); app.launchArguments = ["--ui-testing", "--preserve-test-ledger", "--profile-settings-test"]; app.launch()
        openSettings()
        XCTAssertEqual(app.staticTexts["profile-display-name"].label, "Test Member Updated")
        XCTAssertEqual(app.staticTexts["profile-member-since"].label, "Member since 2021")
        saveScreen("Settings profile photo name and member year")
        tap(app.buttons["profile-settings-header"])
        XCTAssertTrue(app.buttons["change-profile-photo"].exists)
        XCTAssertFalse(app.sliders["profile-frame-size"].exists)
        XCTAssertFalse(app.buttons["reset-profile-frame-size"].exists)
        saveScreen("Fixed larger Settings profile photo without size controls")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["profile-settings-header"])
        XCTAssertFalse(app.sliders["profile-frame-size"].exists)
        saveScreen("Profile settings photo and name controls")
    }
    func testProfilePhotoCropSaveReeditCancelAndRemove() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--profile-photo-test"]; app.launch()
        openProfilePhoto()
        XCTAssertTrue(app.buttons["profile-choose-photo"].exists)
        XCTAssertFalse(app.buttons["profile-adjust-photo"].exists)
        tap(app.buttons["profile-test-photo"])
        XCTAssertTrue(app.navigationBars["Adjust photo"].waitForExistence(timeout: 5))
        tap(app.buttons["profile-zoom-in"]); tap(app.buttons["profile-zoom-in"])
        XCTAssertEqual(app.staticTexts["profile-zoom-value"].label, "150% zoom")
        let preview = app.descendants(matching: .any).matching(identifier: "profile-crop-preview").firstMatch
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5)).press(forDuration: 0.1,
            thenDragTo: preview.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)))
        saveScreen("Logo shaped profile photo crop and zoom")
        tap(app.buttons["profile-rotate"])
        XCTAssertEqual(app.staticTexts["profile-zoom-value"].label, "100% zoom")
        tap(app.buttons["profile-zoom-in"])
        tap(app.buttons["profile-save-crop"])
        XCTAssertTrue(app.buttons["profile-adjust-photo"].waitForExistence(timeout: 5))
        dock.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Settings"].exists)
        saveScreen("Profile photo on the Settings tab")
        app.terminate(); app.launchArguments = ["--ui-testing", "--preserve-test-ledger", "--profile-photo-test"]; app.launch()
        openProfilePhoto(); tap(app.buttons["profile-adjust-photo"])
        XCTAssertEqual(app.staticTexts["profile-zoom-value"].label, "125% zoom")
        tap(app.buttons["profile-reset-crop"])
        XCTAssertEqual(app.staticTexts["profile-zoom-value"].label, "100% zoom")
        tap(app.navigationBars.buttons["Cancel"])
        tap(app.buttons["profile-adjust-photo"])
        XCTAssertEqual(app.staticTexts["profile-zoom-value"].label, "125% zoom")
        tap(app.navigationBars.buttons["Cancel"])
        tap(app.buttons["profile-remove-photo"])
        tap(app.buttons.matching(identifier: "confirm-remove-profile-photo").firstMatch)
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["profile-adjust-photo"])
        waitForExpectations(timeout: 5)
        dock.buttons["Home"].tap()
        saveScreen("Settings tab after removing the profile photo")
    }
    func testCardArtworkSelectionPersistsAndStandardDisplayRemainsAvailable() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--bank-import-test", "--card-artwork-test"]; app.launch()
        accounts(); tap(app.buttons["import-bank-plaid"])
        let account = app.buttons["account-Test Bank · Checking · ··1234"]
        XCTAssertTrue(account.waitForExistence(timeout: 15)); tap(account)
        tap(app.buttons["choose-card-design"])
        XCTAssertTrue(app.buttons["card-artwork-automatic"].label.contains("selected"))
        tapAboveDock(app.buttons["card-artwork-fixture-premium"])
        XCTAssertTrue(app.buttons["card-artwork-fixture-premium"].label.contains("selected"))
        saveScreen("Synthetic card artwork selection")
        dock.buttons["Home"].tap()
        tap(app.buttons["wallet-reveal"])
        let front = app.buttons["wallet-front-card"]
        XCTAssertTrue(front.waitForExistence(timeout: 5))
        XCTAssertTrue(front.label.contains("$123.45"))
        saveScreen("Synthetic original artwork in revealed wallet")
        tap(front)
        XCTAssertTrue(app.buttons["choose-card-design"].waitForExistence(timeout: 5))
        app.terminate(); app.launchArguments = ["--ui-testing", "--preserve-test-ledger", "--bank-import-test", "--card-artwork-test"]; app.launch()
        accounts(); tap(app.buttons["account-Test Bank · Checking · ··1234"])
        tap(app.buttons["choose-card-design"])
        XCTAssertTrue(app.buttons["card-artwork-fixture-premium"].label.contains("selected"))
        tapAboveDock(app.buttons["card-artwork-standard"])
        XCTAssertTrue(app.buttons["card-artwork-standard"].label.contains("selected"))
    }
    func testCardArtworkUnavailableKeepsStandardDisplay() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--bank-import-test"]; app.launch()
        accounts(); tap(app.buttons["import-bank-plaid"])
        XCTAssertTrue(app.buttons["account-Test Bank · Checking · ··1234"].waitForExistence(timeout: 15))
        tap(app.buttons["account-Test Bank · Checking · ··1234"]); tap(app.buttons["choose-card-design"])
        XCTAssertTrue(app.staticTexts["Original artwork isn’t available for this bank yet."].exists)
        XCTAssertFalse(app.buttons["card-artwork-fixture-premium"].exists)
        tapAboveDock(app.buttons["card-artwork-standard"])
        XCTAssertTrue(app.buttons["card-artwork-standard"].label.contains("selected"))
    }
    func testWalletHideDoesNotOpenCardDetails() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--bank-import-test", "--wallet-test"]; app.launch()
        accounts(); tap(app.buttons["import-bank-plaid"])
        XCTAssertTrue(app.buttons["account-Test Bank · Checking · ··1234"].waitForExistence(timeout: 15))
        dock.buttons["Home"].tap()
        let control = app.buttons["wallet-reveal"]
        let card = app.buttons["wallet-front-card"]
        let width = control.frame.width
        for _ in 0..<2 {
            tap(control)
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            XCTAssertEqual(control.label, "Hide card")
            XCTAssertEqual(control.frame.width, width, accuracy: 0.5)
            // Use a physical touch at the button center to catch overlapping card hit targets.
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            expectation(for: NSPredicate(format: "label == %@", "Reveal card"), evaluatedWith: control)
            waitForExpectations(timeout: 5)
            XCTAssertFalse(card.exists)
            XCTAssertFalse(app.buttons["delete-card"].exists)
        }
        tap(control)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tap(card)
        XCTAssertTrue(app.navigationBars["Test Bank · Checking · ··1234"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["delete-card"].exists)
    }
    func testWalletSwipeDetailsDeleteAndRestore() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--bank-import-test", "--wallet-test"]; app.launch()
        accounts(); tap(app.buttons["import-bank-plaid"])
        XCTAssertTrue(app.buttons["account-Test Bank · Checking · ··1234"].waitForExistence(timeout: 15))
        dock.buttons["Home"].tap()
        XCTAssertFalse(app.buttons["Edit"].exists)
        XCTAssertFalse(app.buttons["primary-account-menu"].exists)
        let control = app.buttons["wallet-reveal"]
        let width = control.frame.width
        tap(control)
        let card = app.buttons["wallet-front-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.label.contains("$123.45"))
        XCTAssertEqual(control.frame.width, width, accuracy: 0.5)
        saveScreen("Revealed tilted stack and rolling balance")
        card.swipeLeft()
        expectation(for: NSPredicate(format: "label CONTAINS %@", "Savings"), evaluatedWith: card)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(card.label.contains("$200.00"))
        tap(app.segmentedControls.buttons["Subscriptions"])
        XCTAssertTrue(app.staticTexts["Other Account Service"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Fixture Cafe"].exists)
        saveScreen("Next card and matching subscriptions")
        tap(card)
        XCTAssertTrue(app.navigationBars["Other Bank · Savings · ··9876"].waitForExistence(timeout: 5))
        tap(app.buttons["delete-card"])
        let confirm = app.buttons.matching(identifier: "confirm-delete-card").firstMatch
        if confirm.waitForExistence(timeout: 2) { confirm.tap() }
        else {
            let buttons = app.buttons.matching(NSPredicate(format: "label == %@", "Delete Card"))
            buttons.element(boundBy: buttons.count - 1).tap()
        }
        XCTAssertTrue(app.buttons["wallet-reveal"].waitForExistence(timeout: 5))
        openSettings()
        if app.navigationBars["Accounts"].exists { app.navigationBars.buttons.firstMatch.tap() }
        tap(app.buttons["Archive"])
        tap(app.buttons["Other Bank · Savings · ··9876"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "Other Account Service")).firstMatch.waitForExistence(timeout: 5))
        saveScreen("Archived card with transaction history")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Restore"].firstMatch)
        XCTAssertTrue(app.buttons["Other Bank · Savings · ··9876"].waitForNonExistence(timeout: 5))
    }
    func testQuickStartupRefreshFinishesBeforeHome() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--bank-import-test", "--wallet-startup-test"]
        app.launch()
        XCTAssertTrue(app.buttons["wallet-reveal"].waitForExistence(timeout: 4))
        let total = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "wallet-total-balance", "$123.45")).firstMatch
        XCTAssertTrue(total.exists)
        saveScreen("First Home frame has refreshed balance")
    }
    func testStartupWaitsForBalanceRefreshBeforeShowingHome() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--bank-import-test", "--wallet-startup-test", "--wallet-startup-timeout-test"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Loading balances"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.staticTexts["Last updated"].exists)
        XCTAssertFalse(app.buttons["wallet-reveal"].exists, "Home must stay closed while its balance is still being refreshed.")
        let savedTotal = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "wallet-total-balance", "$9.99")).firstMatch
        XCTAssertFalse(savedTotal.exists)
        saveScreen("Loading balances without date or time while bank refresh runs")
        let updatedTotal = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "wallet-total-balance", "$123.45")).firstMatch
        XCTAssertTrue(updatedTotal.waitForExistence(timeout: 15), "The first Home frame must show the completed balance refresh.")
        XCTAssertFalse(app.staticTexts["Loading balances"].exists)
        XCTAssertFalse(savedTotal.exists)
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "Fixture Cafe").firstMatch.exists)
        saveScreen("First Home after loading shows refreshed balances and activity")
        app.terminate()
        app.launchArguments = ["--ui-testing", "--preserve-test-ledger", "--bank-import-test", "--wallet-startup-test", "--offline-bank"]
        app.launch()
        XCTAssertTrue(updatedTotal.waitForExistence(timeout: 4), "The completed refresh must survive the next offline launch.")
    }
    func testStartupRefreshFailureOpensSavedBalancesWithWarning() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--bank-import-test", "--wallet-startup-test", "--wallet-startup-failure-test"]
        app.launch()
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "wallet-total-balance", "$9.99")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Bank update failed. Showing saved balances."].exists)
        XCTAssertFalse(app.staticTexts["Loading balances"].exists)
        saveScreen("Failed launch refresh keeps saved balances and shows warning")
    }
    func testOfflineStartupKeepsSavedBalancesWithoutHanging() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--bank-import-test", "--wallet-startup-test", "--offline-bank"]
        app.launch()
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "wallet-total-balance", "$9.99")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["bank-offline-warning"].exists)
        XCTAssertFalse(app.staticTexts["Loading balances"].exists)
    }
    func testRememberedSignInDoesNotWaitForAccountService() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--auth-startup-test"]
        let started = Date()
        app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 3))
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertFalse(app.staticTexts["Opening your ledger…"].exists)
    }
    func testQuickAddUsesSelectedGroceryDay() {
        dock.buttons["Groceries"].tap()
        tap(app.buttons["Next day"])
        enter("Quick add, e.g. Bread", "Test sourdough")
        tap(app.buttons["Add item"])
        let check = app.buttons["Check off Test sourdough"]
        XCTAssertTrue(check.waitForExistence(timeout: 4))
        tap(check)
        let undo = app.buttons["Uncheck Test sourdough"]
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        tap(app.buttons["Previous day"])
        XCTAssertFalse(undo.exists)
        tap(app.buttons["Next day"])
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
    }

    func testFirstOpenShowsCurrentBuildAndMenu() {
        let names = dock.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(names, ["Home", "Budgets", "Groceries", "Activity", "Nova"])
        openSettings()
        let version = app.descendants(matching: .any).matching(identifier: "installed-app-version").firstMatch
        reveal(version)
        XCTAssertTrue(version.label.contains("0.1.0 (10)"))
        saveScreen("First open shows installed build 7")
    }
    func testPersonalizedCashNoteRevealsAndUpdatesCashBalance() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--profile-photo-test"]; app.launch()
        openProfilePhoto()
        tap(app.buttons["profile-test-photo"])
        tap(app.buttons["profile-save-crop"])
        dock.buttons["Home"].tap()
        accounts()
        tap(app.buttons["add-cash"])
        let cash = app.textFields["cash-on-hand"]
        XCTAssertTrue(cash.waitForExistence(timeout: 5))
        cash.typeText("42.50")
        tap(app.buttons["save-cash"])
        dock.buttons["Home"].tap()
        tap(app.buttons["wallet-reveal"])
        let front = app.buttons["wallet-front-card"]
        XCTAssertTrue(front.waitForExistence(timeout: 5))
        XCTAssertTrue(front.label.contains("$42.50"))
        saveScreen("Reference green guilloche cash note without profile photo")
        tap(app.buttons["wallet-reveal"])
        XCTAssertTrue(app.buttons["wallet-reveal"].label.contains("Reveal"))
        accounts()
        tap(app.buttons["cash-balance-Cash"])
        XCTAssertTrue(cash.waitForExistence(timeout: 5))
        cash.typeText("60.00")
        tap(app.buttons["save-cash"])
        dock.buttons["Home"].tap()
        tap(app.buttons["wallet-reveal"])
        XCTAssertTrue(front.label.contains("$60.00"))
        tap(front)
        XCTAssertTrue(app.buttons["delete-card"].waitForExistence(timeout: 5))
    }
    func testZeroBalanceCanBeReplacedByTypingWithDecimalKeyboard() {
        accounts(); addAccount("Zero checking", "0.00")
        tap(app.buttons["account-Zero checking"])
        tap(app.buttons["Update Balance"])
        let amount = app.textFields["Available balance (USD)"]
        tap(amount); amount.typeText("50")
        XCTAssertEqual(amount.value as? String, "50")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.keyboards.keys["q"].exists)
        XCTAssertTrue(app.keyboards.keys["5"].exists || app.keyboards.buttons["5"].exists)
        saveScreen("Zero balance replaced without clearing and decimal keyboard")
        tap(app.buttons["save-manual-account"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "$50.00")).firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["Update Balance"])
        tap(amount); amount.typeText("75")
        XCTAssertEqual(amount.value as? String, "75", "A prefilled amount should be selected for replacement.")
        tap(app.buttons["save-manual-account"])
    }
    func testHomeHeaderUsesAssistantOrb() {
        let orb = app.buttons["open-voice"]
        XCTAssertTrue(orb.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["profile-photo-button"].exists)
        XCTAssertTrue(app.staticTexts["Accounts"].exists)
        XCTAssertGreaterThanOrEqual(orb.frame.width, 44)
        XCTAssertGreaterThanOrEqual(orb.frame.height, 44)
        saveScreen("Home with Nova orb")
        tap(orb)
        waitForNova("On, listening")
        XCTAssertFalse(app.navigationBars["Nova"].exists)
        nova.tap(); waitForNova("Off")
        XCTAssertTrue(dock.buttons["Home"].waitForExistence(timeout: 5))
    }
    func testCameraDeniedIsHandledOnlyWhenCameraIsUsed() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--camera-denied-test"]; app.launch()
        XCTAssertFalse(app.buttons["camera-open-settings"].exists)
        openShoppingFromQuickAccess()
        tap(app.buttons["shopping-scan-label"])
        XCTAssertTrue(app.buttons["camera-open-settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Camera access needed"].exists)
        saveScreen("Camera denied after scan action with recovery route")
        tap(app.buttons["Close"])
        XCTAssertTrue(app.buttons["shopping-scan-label"].waitForExistence(timeout: 5))
    }
    func testExpiredRememberedSignInStillOpensSavedLedgerPromptly() {
        app.terminate()
        app.launchArguments = ["--ui-testing", "--auth-startup-test", "--expired-auth-test"]
        let started = Date()
        app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 3))
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }
    func testCartDoesNotRecordExpenseAndPricePersists() {
        dock.buttons["Groceries"].tap(); tap(app.buttons["Add grocery item"])
        enter("Item name", "Apples"); enter("Price per unit (USD, optional)", "1.49")
        tap(app.buttons["Add to Cart"])
        XCTAssertTrue(app.staticTexts["Apples"].waitForExistence(timeout: 5))
        dock.buttons["Activity"].tap()
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "Apples").firstMatch.exists)
        restart(); dock.buttons["Groceries"].tap()
        XCTAssertTrue(app.staticTexts["Apples"].waitForExistence(timeout: 5))
        let apples = app.buttons.containing(.staticText, identifier: "Apples").firstMatch
        tap(apples)
        enter("Price per each (USD)", "3.49"); tap(app.navigationBars.buttons["Save Price"])
        XCTAssertTrue(app.staticTexts["Price saved"].waitForExistence(timeout: 5))
        // "Price saved" is screen state only; relaunch to check both prices were stored.
        restart(); dock.buttons["Groceries"].tap(); tap(apples)
        reveal(app.staticTexts["Store not specified, $1.49"])
        reveal(app.staticTexts["Store not specified, $3.49"])
    }
    func testShoppingModeAddsDirectlyWithoutCategoryOrAccount() {
        app.terminate()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        openShoppingFromQuickAccess()
        XCTAssertTrue(app.buttons["shopping-scan-label"].exists)
        XCTAssertFalse(app.buttons["shopping-add-cart"].isEnabled)
        XCTAssertTrue(app.pickerWheels.firstMatch.exists)
        XCTAssertFalse(app.buttons["Increase quantity"].exists)
        enter("Item or purchase name", "Donut")
        enter("shopping-unit-price", "2.50")
        app.pickerWheels.firstMatch.adjust(toPickerWheelValue: "2")
        XCTAssertTrue((app.pickerWheels.firstMatch.value as? String ?? "").hasPrefix("2"))
        tap(app.buttons["shopping-add-cart"])
        XCTAssertTrue(app.staticTexts["shopping-cart-confirmation"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Shopping Mode"].exists)
        XCTAssertFalse(app.navigationBars["Shopping Item"].exists)
        XCTAssertFalse(app.buttons["shopping-add-cart"].isEnabled)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        reveal(app.textFields["Item or purchase name"])
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Shopping Mode direct cart"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tap(app.buttons["Done"])
        dock.buttons["Activity"].tap()
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "Donut").firstMatch.exists)
        restart()
        dock.buttons["Groceries"].tap()
        let donut = app.buttons.containing(.staticText, identifier: "Donut").firstMatch
        XCTAssertTrue(donut.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.containing(.staticText, identifier: "Donut").count, 1)
        XCTAssertTrue(donut.staticTexts["2 × each · Planned"].exists)
        XCTAssertTrue(donut.staticTexts["$5.00"].exists)
    }
    func testShoppingModeNameOnlyCart() {
        openShoppingFromQuickAccess()
        enter("Item or purchase name", "Ice cream")
        tap(app.buttons["shopping-add-cart"])
        XCTAssertTrue(app.staticTexts["shopping-cart-confirmation"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Shopping Mode name-only cart"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tap(app.buttons["Done"])
        dock.buttons["Groceries"].tap()
        XCTAssertTrue(app.staticTexts["Ice cream"].waitForExistence(timeout: 5))
    }
    func testGroceryChecklistPersistsAndKeepsItemDetailsAccessible() {
        openShoppingFromQuickAccess()
        enter("Item or purchase name", "Rice")
        enter("shopping-unit-price", "3.50")
        tap(app.buttons["shopping-add-cart"])
        XCTAssertTrue(app.staticTexts["shopping-cart-confirmation"].waitForExistence(timeout: 5))
        tap(app.buttons["Done"])

        dock.buttons["Groceries"].tap()
        let check = app.buttons["Check off Rice"]
        let uncheck = app.buttons["Uncheck Rice"]
        tap(check)
        XCTAssertTrue(uncheck.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Rice"].exists)

        restart()
        dock.buttons["Groceries"].tap()
        XCTAssertTrue(uncheck.waitForExistence(timeout: 5))
        tap(app.buttons.containing(.staticText, identifier: "Rice").firstMatch)
        XCTAssertTrue(app.navigationBars["Rice"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Record Purchase"].exists)
        tap(app.navigationBars.buttons["Done"])
        tap(uncheck)
        XCTAssertTrue(check.waitForExistence(timeout: 5))
    }
    func testPeriodSwipesMoveInCalendarOrderWithoutOpeningGroceryRows() {
        openShoppingFromQuickAccess()
        enter("Item or purchase name", "Swipe test rice")
        enter("shopping-unit-price", "3.50")
        tap(app.buttons["shopping-add-cart"])
        tap(app.buttons["Done"])

        dock.buttons["Groceries"].tap()
        let item = app.staticTexts["Swipe test rice"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        let y = (item.frame.midY - app.frame.minY) / app.frame.height
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: y))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.buttons["Yesterday"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Swipe test rice"].exists)
        end.press(forDuration: 0.05, thenDragTo: start)
        XCTAssertTrue(app.buttons["Today"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Check off Swipe test rice"].exists)

        dock.buttons["Budgets"].tap()
        let monthMenu = app.buttons["budget-month-menu"]
        app.scrollViews.firstMatch.swipeLeft()
        XCTAssertEqual(monthMenu.label, "Next month")
        app.scrollViews.firstMatch.swipeRight()
        XCTAssertEqual(monthMenu.label, "This month")

        dock.buttons["Activity"].tap()
        app.scrollViews.firstMatch.swipeRight()
        XCTAssertTrue(app.buttons["Last month"].waitForExistence(timeout: 5))
        app.scrollViews.firstMatch.swipeLeft()
        XCTAssertTrue(app.buttons["This month"].waitForExistence(timeout: 5))
    }
    func testShoppingModeQuantityFlowsIntoPurchaseAndLinksCart() {
        accounts(); addAccount("Checking", "100.00")
        dock.buttons["Home"].tap(); openShoppingFromQuickAccess()
        enter("Item or purchase name", "Donut")
        enter("shopping-unit-price", "2.50")
        app.pickerWheels.firstMatch.adjust(toPickerWheelValue: "2")
        tap(app.buttons["Category, Choose an envelope"])
        tap(app.collectionViews.buttons["Food & coffee"])
        XCTAssertTrue(app.staticTexts["Cash after purchase & bills, $95.00"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        tap(app.buttons["shopping-add-cart"])
        XCTAssertTrue(app.staticTexts["shopping-cart-confirmation"].waitForExistence(timeout: 5), "Add to Cart missed the tap")
        tap(app.buttons["shopping-record-purchase"])
        XCTAssertEqual(app.textFields["Amount (USD)"].value as? String, "5.00")
        tap(app.navigationBars.buttons["Save"])
        XCTAssertTrue(app.navigationBars["Add manual expense"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Saved in today’s purchases."].exists)
        XCTAssertFalse(app.buttons["shopping-record-purchase"].isEnabled)
        tap(app.buttons["Done"])
        dock.buttons["Groceries"].tap()
        let donut = app.buttons.containing(.staticText, identifier: "Donut").firstMatch
        XCTAssertTrue(donut.staticTexts["2 × each · Purchased"].exists)
        accounts(); tap(app.buttons["account-Checking"])
        XCTAssertTrue(app.staticTexts["Available balance, $95.00"].exists)
    }
    func testAddToCartWorksWithTheNumberKeyboardOpen() {
        accounts(); addAccount("Checking", "100.00")
        dock.buttons["Home"].tap(); openShoppingFromQuickAccess()
        tap(app.buttons["Category, Choose an envelope"])
        tap(app.collectionViews.buttons["Food & coffee"])
        // The price comes last, so the keyboard is still open below the budget check.
        enter("shopping-unit-price", "2.50")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        tap(app.buttons["shopping-hide-keyboard"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        tap(app.textFields["shopping-unit-price"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        saveScreen("Shopping with the number keyboard open")
        tap(app.buttons["shopping-add-cart"])
        XCTAssertTrue(app.staticTexts["shopping-cart-confirmation"].waitForExistence(timeout: 5), "Add to Cart missed the tap")
    }
    func testTypedShoppingPlanPrefillsAndStaysReviewable() {
        dock.buttons["Groceries"].tap(); tap(app.buttons["Add grocery item"])
        enter("Ice cream tomorrow at Costco at 5 PM", "I want ice cream tomorrow when I go to Costco at 5 PM")
        tap(app.buttons["Fill Details for Review"])
        let item = app.textFields["Item name"], shop = app.textFields["Store (optional)"]
        reveal(item); XCTAssertEqual(item.value as? String, "ice cream")
        reveal(shop); XCTAssertEqual(shop.value as? String, "Costco")
        // Cancel rather than requesting notification or microphone permissions.
        tap(app.buttons["Cancel"])
    }
    func testCashDoesNotDeductChecking() {
        accounts(); addAccount("Checking", "100.00")
        dock.buttons["Home"].tap(); tap(app.buttons["Record Purchase"])
        enter("Merchant or description", "Cash coffee"); enter("Amount (USD)", "5.00")
        chooseCategory("Food & coffee")
        tap(app.buttons["expense-paid-from"])
        tap(app.buttons["Cash wallet"])
        tap(app.navigationBars.buttons["Save"])
        XCTAssertTrue(app.navigationBars["Add manual expense"].waitForNonExistence(timeout: 5))
        accounts(); XCTAssertTrue(app.buttons["account-Cash wallet"].waitForExistence(timeout: 5))
        tap(app.buttons["account-Checking"])
        XCTAssertTrue(app.staticTexts["Available balance, $100.00"].waitForExistence(timeout: 5))
    }
    func testWholeFieldTapFocusesInput() {
        tap(app.buttons["Record Purchase"])
        let field = app.textFields["Merchant or description"]
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        field.typeText("Wide tap")
        XCTAssertEqual(field.value as? String, "Wide tap")
    }
    func testFutureCartOpensItsDateAndPlanCanBeEdited() {
        dock.buttons["Groceries"].tap(); tap(app.buttons["Add grocery item"])
        XCTAssertFalse(app.buttons["Add to Cart"].isEnabled)
        enter("Ice cream tomorrow at Costco at 5 PM", "I want apples tomorrow at Costco")
        tap(app.buttons["Fill Details for Review"])
        tap(app.buttons["Add to Cart"])
        XCTAssertTrue(app.staticTexts["apples"].waitForExistence(timeout: 5))
        tap(app.buttons.containing(.staticText, identifier: "apples").firstMatch)
        tap(app.buttons["Edit Shopping Plan"])
        let shop = app.textFields["plan-store"]
        tap(shop); shop.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "Target")
        tap(app.navigationBars["Edit Shopping Plan"].buttons["Save"])
        XCTAssertTrue(app.staticTexts["Store, Target"].waitForExistence(timeout: 5))
        restart(); dock.buttons["Groceries"].tap(); tap(app.buttons["Next day"])
        XCTAssertTrue(app.staticTexts["apples"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Target"].exists)
    }

    // MARK: Nova's reply card, card designs and careless input

    private func proposeOatMilk() {
        openNovaMessages()
        let suggestion = app.buttons["Add two oat milks to groceries"]
        if suggestion.waitForExistence(timeout: 1) { tap(suggestion) }
        else { // The chat keeps its history, so later requests are typed.
            let composer = app.descendants(matching: .any)["voice-transcript"]
            tap(composer); composer.typeText("Add two oat milks to groceries")
        }
        tap(app.buttons["voice-review"])
        XCTAssertTrue(app.buttons["voice-save"].waitForExistence(timeout: 5))
        tap(app.buttons["nova-chat-close"])
        XCTAssertTrue(app.navigationBars["Nova"].waitForNonExistence(timeout: 5))
    }
    func testNovaCardSavesOnceEvenWhenSaveIsDoubleTapped() {
        dock.buttons["Groceries"].tap()
        proposeOatMilk()
        XCTAssertFalse(app.staticTexts["oat milks"].exists, "Nothing may be saved before Save")
        let save = app.buttons["voice-save"]
        XCTAssertEqual(save.label, "Save"); XCTAssertGreaterThanOrEqual(save.frame.height, 44)
        save.doubleTap()
        XCTAssertTrue(app.staticTexts["oat milks"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "oat milks").count, 1)
    }
    func testNovaCardDontSaveAndCloseLeaveGroceriesUnchanged() {
        dock.buttons["Groceries"].tap()
        proposeOatMilk()
        tap(app.buttons["voice-dont-save"])
        XCTAssertTrue(app.buttons["voice-save"].waitForNonExistence(timeout: 5))
        proposeOatMilk()
        // Turning Nova off with a change still waiting must not save it.
        nova.tap(); waitForNova("On, check this")
        nova.tap(); waitForNova("Off")
        XCTAssertTrue(app.buttons["voice-save"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(dock.buttons["Groceries"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["oat milks"].exists)
        restart(); dock.buttons["Groceries"].tap()
        XCTAssertFalse(app.staticTexts["oat milks"].waitForExistence(timeout: 2))
    }
    func testNatureCardDesignCanBeChosenAndIsKeptAfterRestart() {
        accounts(); addAccount("Checking", "100.00")
        tap(app.buttons["account-Checking"]); tap(app.buttons["choose-card-design"])
        tap(app.buttons["card-design-dahlia"])
        XCTAssertTrue(app.buttons["card-design-dahlia"].label.contains("selected"))
        restart(); accounts(); tap(app.buttons["account-Checking"]); tap(app.buttons["choose-card-design"])
        reveal(app.buttons["card-design-dahlia"])
        XCTAssertTrue(app.buttons["card-design-dahlia"].label.contains("selected"))
        XCTAssertFalse(app.buttons["card-design-tulips"].label.contains("selected"))
    }
    func testSettingsOpensFromHomeWithoutAProfilePhoto() {
        let settings = app.buttons["Settings"]
        XCTAssertGreaterThanOrEqual(settings.frame.width, 44); XCTAssertGreaterThanOrEqual(settings.frame.height, 44)
        settings.tap()
        XCTAssertTrue(app.buttons["Accounts & Cash Wallet"].waitForExistence(timeout: 5))
    }
    func testDoubleTappingSaveRecordsOnePurchase() {
        accounts(); addAccount("Checking", "100.00")
        tap(app.buttons["account-Checking"]); tap(app.buttons["Add Purchase"])
        enter("Merchant or description", "Market"); enter("Amount (USD)", "25.00"); chooseCategory("Groceries")
        let save = app.navigationBars.buttons["Save"]; reveal(save); save.doubleTap()
        XCTAssertTrue(app.staticTexts["Available balance, $75.00"].waitForExistence(timeout: 5))
        restart(); accounts(); tap(app.buttons["account-Checking"])
        XCTAssertTrue(app.staticTexts["Available balance, $75.00"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Purchases (1)"].exists)
    }
    func testExpenseFormRefusesEmptyAndOddAmounts() {
        accounts(); addAccount("Checking", "100.00")
        tap(app.buttons["account-Checking"]); tap(app.buttons["Add Purchase"])
        let save = app.navigationBars.buttons["Save"]
        XCTAssertFalse(save.isEnabled)
        enter("Merchant or description", "Café 🥐 & “quotes”"); chooseCategory("Groceries")
        XCTAssertFalse(save.isEnabled, "An empty amount must not save")
        let amount = app.textFields["Amount (USD)"]
        for odd in ["0", "-5", "abc", "1.2.3", "12.345", "99999999999999999999"] {
            tap(amount); amount.typeText(odd)
            XCTAssertFalse(save.isEnabled, "\(odd) must not save")
            amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24))
        }
        amount.typeText("0.01")
        XCTAssertTrue(save.isEnabled); save.tap()
        XCTAssertTrue(app.staticTexts["Available balance, $99.99"].waitForExistence(timeout: 5))
    }
    func testClosingTheAppDuringSaveKeepsAWholeLedger() {
        accounts(); addAccount("Checking", "100.00")
        tap(app.buttons["account-Checking"]); tap(app.buttons["Add Purchase"])
        enter("Merchant or description", "Market"); enter("Amount (USD)", "25.00"); chooseCategory("Groceries")
        tap(app.navigationBars.buttons["Save"])
        restart(); accounts(); tap(app.buttons["account-Checking"])
        // Either everything was saved or nothing was: never a balance without its purchase.
        let saved = app.staticTexts["Available balance, $75.00"].waitForExistence(timeout: 5)
        XCTAssertTrue(saved || app.staticTexts["Available balance, $100.00"].exists)
        XCTAssertEqual(app.staticTexts["Purchases (1)"].exists, saved)
    }

    // MARK: Signing in and out, with made-up people and no real service

    private func openTestAccounts(_ options: String...) {
        app.terminate(); app.launchArguments = ["--test-accounts"] + options; app.launch()
    }
    private func signIn(_ name: String) {
        tap(app.buttons["Sign in as " + name + " Test"])
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 15))
    }
    private func text(containing value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }
    private func signOut(_ choice: String = "Sign Out") {
        openSettings()
        tap(app.buttons["sign-out"])
        let sheetButton = app.sheets.buttons[choice].firstMatch
        let button = sheetButton.waitForExistence(timeout: 3) ? sheetButton : app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", choice, "sign-out")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 3)); button.tap()
    }
    private var welcome: XCUIElement { app.buttons["Continue with email"] }

    func testSwitchingAccountsNeverShowsTheOtherPersonsData() {
        openTestAccounts("--test-accounts-reset")
        XCTAssertTrue(welcome.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.buttons["Continue with phone"].exists)
        signIn("Avery")
        XCTAssertTrue(text(containing: "$2,400.00").waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "Avery’s Bakery").exists)
        openSettings()
        tap(app.buttons["Bank Updates & Reminders"])
        // An earlier run may already have allowed notifications on this simulator.
        let enable = app.buttons["Enable Notifications"]
        if enable.waitForExistence(timeout: 3) { enable.tap() }
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        app.navigationBars.buttons.firstMatch.tap()
        // The reminder is really scheduled, so finding none after sign-out means something.
        let waiting = app.staticTexts["test-waiting"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label CONTAINS %@", "1 reminders"), evaluatedWith: waiting); waitForExpectations(timeout: 8)
        signOut()
        XCTAssertTrue(welcome.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label CONTAINS %@", "0 reminders, 0 requests"), evaluatedWith: app.staticTexts["test-waiting"]); waitForExpectations(timeout: 5)

        signIn("Jordan")
        XCTAssertTrue(text(containing: "$310.55").waitForExistence(timeout: 5))
        XCTAssertFalse(text(containing: "Avery").exists)
        dock.buttons["Groceries"].tap(); tap(app.buttons["Next day"])
        XCTAssertTrue(text(containing: "Jordan’s juice").waitForExistence(timeout: 5))
        XCTAssertFalse(text(containing: "Avery").exists)
        dock.buttons["Activity"].tap()
        XCTAssertFalse(text(containing: "Avery").waitForExistence(timeout: 1))
        signOut()
        XCTAssertTrue(welcome.waitForExistence(timeout: 5))
        signIn("Avery")
        XCTAssertTrue(text(containing: "Avery’s Bakery").waitForExistence(timeout: 5))
        XCTAssertFalse(text(containing: "Jordan").exists)
    }
    func testRelaunchKeepsThePersonSignedInAndSignOutLasts() {
        openTestAccounts("--test-accounts-reset"); signIn("Jordan")
        openTestAccounts()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
        XCTAssertTrue(text(containing: "$310.55").exists)
        signOut(); XCTAssertTrue(welcome.waitForExistence(timeout: 5))
        openTestAccounts()
        XCTAssertTrue(welcome.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Record Purchase"].exists)
    }
    func testSignInErrorsSayWhatWentWrongAndDontLinger() {
        openTestAccounts("--test-accounts-reset"); tap(welcome)
        enter("Email", "avery@example.invalid")
        tap(app.secureTextFields["Password"]); app.secureTextFields["Password"].typeText("not-the-password")
        tap(app.buttons["email-auth-submit"])
        let message = app.staticTexts["sign-in-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5)); XCTAssertTrue(message.label.contains("don’t match"))
        tap(app.buttons["Forgot Password?"])
        expectation(for: NSPredicate(format: "label CONTAINS %@", "reset link"), evaluatedWith: message); waitForExpectations(timeout: 5)
        tap(app.buttons["Close"])
        XCTAssertTrue(welcome.waitForExistence(timeout: 5))
        XCTAssertTrue(message.waitForNonExistence(timeout: 3), "An old message carried over to the welcome page.")
        openTestAccounts("--test-accounts-offline")
        tap(app.buttons["Sign in as Avery Test"])
        XCTAssertTrue(message.waitForExistence(timeout: 5)); XCTAssertTrue(message.label.contains("offline"))
        XCTAssertFalse(app.buttons["Record Purchase"].exists)
    }
    func testExpiredSignInKeepsTheLedgerOpenAndCanBeRenewed() {
        openTestAccounts("--test-accounts-reset"); signIn("Avery")
        openTestAccounts("--test-accounts-expired")
        XCTAssertTrue(app.buttons["sign-in-again"].waitForExistence(timeout: 15))
        XCTAssertTrue(text(containing: "$2,400.00").exists)
        tap(app.buttons["sign-in-again"])
        XCTAssertEqual(app.textFields["Email"].value as? String, "avery@example.invalid")
        tap(app.secureTextFields["Password"]); app.secureTextFields["Password"].typeText("avery-test-only")
        tap(app.buttons["email-auth-submit"])
        XCTAssertTrue(app.buttons["sign-in-again"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(text(containing: "$2,400.00").waitForExistence(timeout: 5))
    }
    func testSignOutWarnsBeforeLeavingUnsyncedChanges() {
        openTestAccounts("--test-accounts-reset"); signIn("Avery")
        openSettings(); tap(app.buttons["ai-connections-settings"])
        connectAI()
        openTestAccounts("--test-accounts-offline")
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 15))
        dock.buttons["Groceries"].tap(); enter("Quick add, e.g. Bread", "Unsynced bread"); tap(app.buttons["Add item"])
        signOut("Sync, Then Sign Out")
        XCTAssertTrue(app.staticTexts["sign-out-sync-failed"].waitForExistence(timeout: 10))
        XCTAssertFalse(welcome.exists)
        openTestAccounts()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 15))
        signOut(); XCTAssertTrue(welcome.waitForExistence(timeout: 5))
        signIn("Avery"); dock.buttons["Groceries"].tap()
        XCTAssertTrue(text(containing: "Unsynced bread").waitForExistence(timeout: 5))
    }

    // MARK: Turning the phone

    /// The page must be exactly as wide as the phone, never wider with its sides cut off.
    private func homeFitsTheScreen(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        let width = app.windows.firstMatch.frame.width
        for item in [app.buttons["Record Purchase"], app.buttons["Settings"], app.buttons["wallet-reveal"], app.staticTexts["ACCOUNTS"]] {
            XCTAssertTrue(item.waitForExistence(timeout: 5), "\(item) \(when)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(item.frame.minX, 0, "\(item) \(when)", file: file, line: line)
            XCTAssertLessThanOrEqual(item.frame.maxX, width, "\(item) \(when)", file: file, line: line)
        }
        XCTAssertGreaterThanOrEqual(app.staticTexts["ACCOUNTS"].frame.minX, 15, when, file: file, line: line)
    }
    private func turn(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let wide = orientation.isLandscape
        expectation(for: NSPredicate { [app] _, _ in let f = app!.windows.firstMatch.frame; return (f.width > f.height) == wide }, evaluatedWith: nil)
        waitForExpectations(timeout: 8)
        Thread.sleep(forTimeInterval: 0.6)
    }
    func testHomeFitsTheScreenAfterTurningThePhone() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        app.terminate(); app.launchArguments = ["--ui-testing", "--sample-ledger"]; app.launch()
        homeFitsTheScreen("at first")
        turn(.landscapeLeft); turn(.portrait); homeFitsTheScreen("after landscape left")
        tap(app.buttons["wallet-reveal"])
        turn(.landscapeRight); turn(.portrait); homeFitsTheScreen("after landscape right with the card revealed")
        saveScreen("Home after turning the phone")
    }
    /// Every label and control on screen must lie inside the screen's width.
    private func nothingIsCutOff(_ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        let width = app.windows.firstMatch.frame.width, height = app.windows.firstMatch.frame.height
        guard let root = try? app.snapshot() else { return XCTFail("No snapshot of " + screen, file: file, line: line) }
        var cut: [String] = []
        func visit(_ item: any XCUIElementSnapshot) {
            let f = item.frame
            if [.staticText, .button, .textField, .image, .switch].contains(item.elementType), !item.label.isEmpty, item.label != "Emoji", // iOS draws this key past its own edge.
               f.width > 0, f.maxY > 0, f.minY < height, f.maxX > 0, f.minX < width, f.minX < -1 || f.maxX > width + 1 {
                cut.append("\(item.label.prefix(40)) \(Int(f.minX))...\(Int(f.maxX))")
            }
            // Home's cards wait off screen until swiped to.
            if item.identifier != "home-glance" { item.children.forEach(visit) }
        }
        visit(root)
        XCTAssertTrue(cut.isEmpty, "\(screen) (\(Int(width)) pt): \(cut.prefix(6))", file: file, line: line)
    }
    private func turnAround(_ screen: String) {
        for (side, name) in [(UIDeviceOrientation.landscapeLeft, "left"), (.landscapeRight, "right")] {
            turn(side); nothingIsCutOff(screen + " landscape " + name)
            if name == "left" { saveScreen(screen + " landscape") }
            turn(.portrait); nothingIsCutOff(screen + " back in portrait from " + name)
        }
        saveScreen(screen + " after turning")
    }
    private func openSample() {
        continueAfterFailure = true
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        app.terminate(); app.launchArguments = ["--ui-testing", "--sample-ledger"]; app.launch()
        XCTAssertTrue(app.buttons["Record Purchase"].waitForExistence(timeout: 10))
    }
    func testTabsFitAfterTurningThePhone() {
        openSample()
        turnAround("Home")
        for name in ["Budgets", "Groceries", "Activity"] { dock.buttons[name].tap(); turnAround(name) }
        openSettings(); turnAround("Settings")
    }
    func testOtherScreensFitAfterTurningThePhone() {
        openSample()
        nova.tap(); waitForNova("On, listening"); turnAround("Nova listening"); nova.tap()
        openNovaMessages(); turnAround("Nova chat")
        tap(app.descendants(matching: .any)["voice-transcript"]); turnAround("Nova chat with keyboard")
        turn(.landscapeLeft)
        XCTAssertLessThanOrEqual(app.descendants(matching: .any)["voice-transcript"].frame.maxY, app.keyboards.firstMatch.frame.minY + 1, "The keyboard covers what is typed")
        XCTAssertFalse(app.staticTexts["nova-status"].exists, "The status row leaves no room to type on its side.")
        turn(.portrait)
        tap(app.buttons["nova-chat-close"])
        XCTAssertTrue(app.navigationBars["Nova"].waitForNonExistence(timeout: 5))
        tap(app.buttons["Record Purchase"]); XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        tap(app.textFields.firstMatch); turnAround("Record Purchase with keyboard")
        app.terminate(); app.launchArguments = ["--ui-testing", "--sample-ledger"]; app.launch()
        openShoppingFromQuickAccess(); turnAround("Shopping Mode")
        app.terminate(); app.launchArguments = ["--test-accounts", "--test-accounts-reset"]; app.launch()
        XCTAssertTrue(welcome.waitForExistence(timeout: 10)); turnAround("Welcome")
        tap(welcome); tap(app.textFields["Email"]); turnAround("Email sign-in with keyboard")
    }
    func testStartingInLandscapeThenTurningFits() {
        openSample(); app.terminate()
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch(); XCTAssertTrue(dock.waitForExistence(timeout: 10)); Thread.sleep(forTimeInterval: 1)
        nothingIsCutOff("Home started in landscape"); saveScreen("Home started in landscape")
        turn(.portrait); homeFitsTheScreen("after starting in landscape"); nothingIsCutOff("Home after starting in landscape")
    }
    func testHomeCardsTakeTurnsAndWaitAfterASwipe() {
        app.terminate(); app.launchArguments = ["--ui-testing", "--sample-ledger", "--moving-cards"]; app.launch()
        let glance = app.scrollViews["home-glance"], bill = app.buttons["home-next-bill"]
        XCTAssertTrue(glance.waitForExistence(timeout: 10))
        func billShows(within seconds: TimeInterval) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if bill.exists, abs(bill.frame.minX - glance.frame.minX) < 2 { return true }
                Thread.sleep(forTimeInterval: 0.3)
            }
            return false
        }
        XCTAssertTrue(billShows(within: 15), "The next card should come by itself.")
        glance.swipeRight()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(billShows(within: 9), "A swipe should hold the card it chose.")
        XCTAssertTrue(billShows(within: 15), "The cards should start again after the wait.")
        tap(bill); XCTAssertTrue(app.navigationBars["Subscriptions"].waitForExistence(timeout: 5))
    }
    func testHomeCardStaysInPlaceAfterTurningThePhone() {
        openSample()
        let glance = app.scrollViews["home-glance"], card = app.buttons["home-next-bill"]
        glance.swipeLeft(); XCTAssertTrue(card.waitForExistence(timeout: 5))
        for side in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
            turn(side); XCTAssertEqual(card.frame.minX, glance.frame.minX, accuracy: 2, "landscape")
            turn(.portrait); XCTAssertEqual(card.frame.minX, glance.frame.minX, accuracy: 2, "portrait")
            XCTAssertLessThanOrEqual(card.frame.maxX, glance.frame.maxX + 1)
        }
        saveScreen("Home card after turning")
    }
    func testHomeCardsStartOverForTheNextAccount() {
        func cards() -> (city: String, bill: String) {
            let glance = app.scrollViews["home-glance"]
            XCTAssertTrue(glance.waitForExistence(timeout: 5))
            let city = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Test City")).firstMatch
            glance.swipeLeft(); XCTAssertTrue(city.waitForExistence(timeout: 5))
            let bill = app.buttons["home-next-bill"]
            glance.swipeLeft(); XCTAssertTrue(bill.waitForExistence(timeout: 5))
            return (city.label, bill.label)
        }
        openTestAccounts("--test-accounts-reset", "--still-cards"); signIn("Avery")
        let avery = cards()
        XCTAssertTrue(avery.city.contains("Test City 1"), avery.city); XCTAssertTrue(avery.bill.contains("$45.00"), avery.bill)
        signOut(); XCTAssertTrue(welcome.waitForExistence(timeout: 5)); signIn("Jordan")
        XCTAssertTrue(app.scrollViews["home-glance"].staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Jordan")).firstMatch.waitForExistence(timeout: 5), "The cards start again at the greeting.")
        let jordan = cards()
        XCTAssertTrue(jordan.city.contains("Test City 2"), jordan.city); XCTAssertTrue(jordan.bill.contains("$9.99"), jordan.bill)
    }
}
