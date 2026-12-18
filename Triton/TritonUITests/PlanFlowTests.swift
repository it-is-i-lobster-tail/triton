import AppKit
import XCTest

@MainActor
final class PlanFlowTests: XCTestCase {
    func testPlanDisclosureBelongsToItsMonth() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        let picker = control("budget-month", in: window)
        let group = control("open-essentials", in: window)
        let inspector = window.buttons["Done"]

        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.click()
        app.menuItems["October"].click()
        XCTAssertTrue(window.staticTexts["October 2026"].waitForExistence(timeout: 5))
        group.click()
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        XCTAssertEqual(isExpanded(group), true)

        picker.click()
        app.menuItems["September"].click()
        XCTAssertTrue(window.staticTexts["September 2026"].waitForExistence(timeout: 5))
        XCTAssertTrue(inspector.waitForNonExistence(timeout: 5))
        XCTAssertEqual(isExpanded(group), false)

        picker.click()
        app.menuItems["October"].click()
        XCTAssertTrue(window.staticTexts["October 2026"].waitForExistence(timeout: 5))
        XCTAssertEqual(isExpanded(group), true)
        XCTAssertFalse(inspector.exists)
    }

    func testResizingPlanKeepsTheCurrentMonthPageCentered() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        let picker = control("budget-month", in: window)
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.click()
        app.menuItems["December"].click()

        let title = window.staticTexts["plan-month-title"]
        let pager = window.scrollViews["plan-month-pager"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["December 2026"].waitForExistence(timeout: 5))
        XCTAssertTrue(pager.exists)
        let originalWidth = pager.frame.width
        let originalTitleInset = title.frame.minX - pager.frame.minX

        resize(window, width: 920, height: 660)
        XCTAssertLessThan(pager.frame.width, originalWidth - 50)
        let staysCentered = NSPredicate { _, _ in
            title.exists && abs(title.frame.minX - pager.frame.minX - originalTitleInset) < 20
        }
        let expectation = XCTNSPredicateExpectation(predicate: staysCentered, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
        XCTAssertEqual(picker.value as? String, "December")

        control("open-essentials", in: window).click()
        XCTAssertTrue(window.buttons["Done"].waitForExistence(timeout: 5))
        let inspectorTitleInset = title.frame.minX - pager.frame.minX
        resize(window, width: 1120, height: 690)
        let staysCenteredWithInspector = NSPredicate { _, _ in
            title.exists && abs(title.frame.minX - pager.frame.minX - inspectorTitleInset) < 20
        }
        let inspectorExpectation = XCTNSPredicateExpectation(predicate: staysCenteredWithInspector, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [inspectorExpectation], timeout: 5), .completed)
        XCTAssertEqual(picker.value as? String, "December")
    }

    func testScrollingPlanPagesUpdatesTheToolbarMonthPicker() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        let picker = control("budget-month", in: window)
        let year = control("budget-year", in: window)
        XCTAssertTrue(window.staticTexts["November 2026"].waitForExistence(timeout: 5))
        let pager = window.scrollViews["plan-month-pager"]
        XCTAssertTrue(pager.exists)
        let center = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))

        center.scroll(byDeltaX: pager.frame.width, deltaY: 0)
        XCTAssertTrue(window.staticTexts["October 2026"].waitForExistence(timeout: 5),
                      "Month picker after scrolling backward is \(String(describing: picker.value))")
        XCTAssertEqual(picker.value as? String, "October")

        center.scroll(byDeltaX: -pager.frame.width, deltaY: 0)
        XCTAssertTrue(window.staticTexts["November 2026"].waitForExistence(timeout: 5))
        XCTAssertEqual(picker.value as? String, "November")

        center.scroll(byDeltaX: -pager.frame.width, deltaY: 0)
        XCTAssertTrue(window.staticTexts["December 2026"].waitForExistence(timeout: 5))
        center.scroll(byDeltaX: -pager.frame.width, deltaY: 0)
        XCTAssertTrue(window.staticTexts["January 2027"].waitForExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["PLANNING"].exists)
        XCTAssertEqual(year.value as? String, "2027")
        XCTAssertEqual(picker.value as? String, "January")
    }

    func testBudgetMonthPickerOpensAndSwitchesMonth() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        let picker = control("budget-month", in: window)
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let year = control("budget-year", in: window)
        XCTAssertTrue(year.exists)
        XCTAssertLessThan(year.frame.maxX, picker.frame.minX)
        let more = control("ellipsis", in: window)
        XCTAssertTrue(more.exists)
        XCTAssertLessThan(window.frame.maxX - more.frame.maxX, 40)
        XCTAssertLessThan(picker.frame.maxX, more.frame.minX)
        XCTAssertTrue(window.staticTexts["November 2026"].exists)
        picker.click()

        let october = app.menuItems["October"]
        XCTAssertTrue(october.waitForExistence(timeout: 5))
        october.click()
        XCTAssertTrue(october.waitForNonExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["October 2026"].waitForExistence(timeout: 5))
    }

    func testTransactionPagesStopAtTheCurrentMonth() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        let picker = control("budget-month", in: window)
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.click()
        app.menuItems["December"].click()
        XCTAssertTrue(window.staticTexts["December 2026"].waitForExistence(timeout: 5))

        openTransactions(in: window)
        let pager = window.scrollViews["transactions-month-pager"]
        XCTAssertTrue(pager.waitForExistence(timeout: 5))
        XCTAssertTrue(pager.staticTexts["NOVEMBER 2026"].waitForExistence(timeout: 5))
        XCTAssertEqual(picker.value as? String, "November")
        picker.click()
        XCTAssertTrue(app.menuItems["October"].exists)
        XCTAssertFalse(app.menuItems["December"].exists)
        app.typeKey(.escape, modifierFlags: [])

        let center = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.scroll(byDeltaX: pager.frame.width, deltaY: 0)
        XCTAssertTrue(pager.staticTexts["OCTOBER 2026"].waitForExistence(timeout: 5))
        XCTAssertEqual(picker.value as? String, "October")

        center.scroll(byDeltaX: -pager.frame.width, deltaY: 0)
        XCTAssertTrue(pager.staticTexts["NOVEMBER 2026"].waitForExistence(timeout: 5))
        center.scroll(byDeltaX: -pager.frame.width, deltaY: 0)
        XCTAssertEqual(picker.value as? String, "November")
        XCTAssertFalse(pager.staticTexts["DECEMBER 2026"].exists)
    }

    func testTransactionsShowSourceAccountBeforeAmountInBothColumnModes() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        openTransactions(in: window)

        let accountHeader = window.buttons["Account"]
        let amountHeader = window.buttons["Amount"]
        XCTAssertTrue(accountHeader.waitForExistence(timeout: 3))
        XCTAssertLessThan(accountHeader.frame.maxX, amountHeader.frame.minX)

        let original = window.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "November rent", "Bank of Rosie Checking")
        ).firstMatch
        original.click()
        settled(control("purchase-account", in: window)).click()
        let accountSearch = app.textFields["Search accounts"]
        XCTAssertTrue(accountSearch.waitForExistence(timeout: 3))
        accountSearch.click()
        accountSearch.typeText("credit")
        let creditCard = app.buttons["Bank of Rosie Credit Card"]
        XCTAssertTrue(creditCard.exists)
        XCTAssertFalse(app.buttons["Bank of Rosie Checking"].exists)
        creditCard.click()

        control("purchase-pocket", in: window).click()
        let envelopeSearch = app.textFields["Search envelopes"]
        XCTAssertTrue(envelopeSearch.waitForExistence(timeout: 3))
        envelopeSearch.click()
        envelopeSearch.typeText("grocer")
        app.buttons["Groceries"].click()
        window.buttons["Done"].click()

        let reassigned = window.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
                        "November rent", "Bank of Rosie Credit Card", "Groceries")
        ).firstMatch
        XCTAssertTrue(reassigned.waitForExistence(timeout: 3))
        XCTAssertTrue(window.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Corner Market", "Bank of Rosie Checking")
        ).firstMatch.exists)

        window.switches.firstMatch.click()
        XCTAssertTrue(window.buttons["Category"].waitForExistence(timeout: 3))
        XCTAssertTrue(reassigned.exists)
        XCTAssertLessThan(accountHeader.frame.maxX, amountHeader.frame.minX)
    }

    func testIncompletePurchaseSuggestsFromNotesAndKeepsNameSearchAvailable() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let addPurchase = control("new-purchase", in: app)
        XCTAssertFalse(addPurchase.exists)
        sidebarItem("Transactions", in: app).click()
        XCTAssertTrue(addPurchase.waitForExistence(timeout: 5))
        app.typeKey("n", modifierFlags: .command)
        let notes = control("purchase-notes", in: app)
        XCTAssertTrue(notes.waitForExistence(timeout: 3))
        notes.click()
        notes.typeText("school supplies for September")

        let category = app.buttons["Category"]
        category.click()
        // The on-device model rates how well the note supports the pick: a direct fit is headed
        // "Suggested", a plausible one "Possible match". Either way the note's category must lead.
        let headings = [app.staticTexts["Suggested"], app.staticTexts["Possible match"]]
        let headed = NSPredicate { _, _ in headings.contains { $0.exists } }
        let search = app.textFields["Search categories"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: headed, object: nil)], timeout: 12), .completed)
        XCTAssertTrue(app.buttons["suggested-category-school supplies"].exists)
        search.click()
        search.typeText("rent")
        XCTAssertTrue(headings.allSatisfy { $0.waitForNonExistence(timeout: 3) })
        XCTAssertTrue(app.buttons["category-rent"].exists)
        search.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(category.value as? String, "Choose a category")
    }

    func testNewPurchaseOffersMerchantCompletionWithoutSelectingOtherFields() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        openTransactions(in: window)
        control("new-purchase", in: app).click()

        let merchant = app.textFields["purchase-merchant"]
        XCTAssertTrue(merchant.waitForExistence(timeout: 4))
        XCTAssertEqual(merchant.value as? String, "")
        app.typeText("T")
        XCTAssertEqual(merchant.value as? String, "T")
        let target = control("merchant-suggestion-target", in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 3))
        target.click()
        XCTAssertEqual(merchant.value as? String, "Target")
        XCTAssertEqual(control("purchase-pocket", in: app).value as? String, "Choose an envelope")
        XCTAssertEqual(control("purchase-account", in: app).value as? String, "Choose an account")
        XCTAssertEqual(control("category", in: app).value as? String, "Choose a category")
        XCTAssertFalse(app.buttons["save-purchase"].isEnabled)
    }

    func testSelectCatalogCategoryInPurchaseInspector() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        openTransactions(in: window)
        let purchase = window.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Corner Market")).firstMatch
        purchase.click()
        let picker = window.buttons["Category"]
        picker.click()
        let search = app.textFields["Search categories"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.click()
        search.typeText("vending")
        let option = app.buttons["Vending Machines"]
        XCTAssertTrue(option.waitForExistence(timeout: 3))
        option.click()
        XCTAssertEqual(picker.value as? String, "Vending Machines")
    }

    func testClickingFilterBackgroundEndsFieldEditing() {
        continueAfterFailure = false
        let window = launch(appearance: "light").windows["plan"]
        sidebarItem("Transactions", in: window).click()
        window.buttons["Filter"].click()
        let heading = window.staticTexts["Filters"]
        let blankSpace = heading.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: 24, dy: 0))

        let minimum = window.textFields["Minimum amount in dollars"]
        settled(minimum).click()
        minimum.typeText("10")
        blankSpace.click()
        XCTAssertTrue(window.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Starbucks")).firstMatch.waitForNonExistence(timeout: 3))

        let search = window.textFields["Search categories"]
        search.click()
        search.typeText("Cof")
        blankSpace.click()
        window.typeKey("x", modifierFlags: [])
        XCTAssertEqual(search.value as? String, "Cof")
        window.buttons["Clear all filters"].click()
        XCTAssertTrue(window.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Starbucks")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(search.exists)
        XCTAssertNotEqual(search.value as? String, "Cof")
    }

    func testCategorySelectionSurvivesChangingFilterBounds() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        sidebarItem("Transactions", in: window).click()
        window.buttons["Filter"].click()
        let coffee = window.buttons["Coffee"]
        coffee.click()

        let minimum = window.textFields["Minimum amount in dollars"]
        minimum.click()
        minimum.typeText("1000")
        minimum.typeKey(.tab, modifierFlags: [])
        XCTAssertTrue(coffee.waitForNonExistence(timeout: 3))
        XCTAssertTrue(window.buttons["Rent"].exists)
        XCTAssertTrue(window.staticTexts["No matching transactions"].exists)

        minimum.click()
        minimum.typeKey("a", modifierFlags: .command)
        minimum.typeKey(.delete, modifierFlags: [])
        minimum.typeKey(.tab, modifierFlags: [])
        XCTAssertTrue(coffee.waitForExistence(timeout: 3))
        let market = window.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Corner Market")).firstMatch
        XCTAssertFalse(market.exists)
        XCTAssertTrue(window.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Starbucks")).firstMatch.exists)
        window.buttons["Reset category filter"].click()
        XCTAssertTrue(market.waitForExistence(timeout: 3))
    }

    func testDoneStaysPinnedWhileFiltersScroll() {
        continueAfterFailure = false
        let window = launch(appearance: "light").windows["plan"]
        resize(window, width: 1040, height: 550)
        sidebarItem("Transactions", in: window).click()
        window.buttons["Filter"].click()
        let done = window.buttons["Done"]
        let search = window.textFields["Search categories"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        let headerY = done.frame.midY
        let searchY = search.frame.midY
        search.scroll(byDeltaX: 0, deltaY: -350)
        XCTAssertLessThan(search.frame.midY, searchY - 10)
        XCTAssertEqual(done.frame.midY, headerY, accuracy: 1)
        attach(window, named: "Pinned filter header after scrolling")
        done.click()
        XCTAssertTrue(done.waitForNonExistence(timeout: 3))
    }

    func testDragReordersEnvelopesWithinBudgetGroup() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let essentials = control("open-essentials", in: app)
        XCTAssertTrue(essentials.waitForExistence(timeout: 5))
        essentials.click()

        let housing = control("envelope-housing", in: app)
        let groceries = control("envelope-groceries", in: app)
        XCTAssertTrue(housing.waitForExistence(timeout: 5))
        XCTAssertTrue(groceries.waitForExistence(timeout: 5))

        let (upper, lower) = housing.frame.minY < groceries.frame.minY ? (housing, groceries) : (groceries, housing)
        func dragAbove(_ source: XCUIElement, _ target: XCUIElement) {
            let destination = target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
            source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .click(forDuration: 0.2, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        func reopenGroupAndAssertOrder(_ first: XCUIElement, above second: XCUIElement) {
            essentials.click()
            XCTAssertTrue(first.waitForNonExistence(timeout: 5))
            essentials.click()
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            XCTAssertTrue(second.waitForExistence(timeout: 5))
            XCTAssertLessThan(first.frame.minY, second.frame.minY)
        }
        dragAbove(lower, upper)
        reopenGroupAndAssertOrder(lower, above: upper)

        // Restore the original preference after exercising the drag.
        dragAbove(upper, lower)
        reopenGroupAndAssertOrder(upper, above: lower)
    }

    func testEnvelopeInspectorActionHighlightsWhileHovered() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        control("open-essentials", in: window).click()
        window.buttons["envelope-groceries"].click()

        let editPlan = settled(linkButton("Edit plan", in: window))
        let outside = window.staticTexts["plan-month-title"]
        outside.hover()
        let resting = editPlan.screenshot().pngRepresentation

        editPlan.hover()
        let highlights = NSPredicate { _, _ in editPlan.screenshot().pngRepresentation != resting }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: highlights, object: nil)],
                                      timeout: 3), .completed, "The action should visibly highlight on hover")

        outside.hover()
        let clears = NSPredicate { _, _ in editPlan.screenshot().pngRepresentation == resting }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: clears, object: nil)],
                                      timeout: 3), .completed, "The highlight should clear when the pointer leaves")
    }

    func testEditEnvelopePlanAndRecordSaving() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let essentials = control("open-essentials", in: window)
        essentials.click()
        window.buttons["envelope-groceries"].click()
        settled(linkButton("Edit plan", in: window)).click()
        let amount = app.textFields["plan-amount"]
        amount.click()
        amount.typeKey("a", modifierFlags: .command)
        amount.typeText("700")
        app.buttons["commit-plan"].click()
        assertAmount("$700", in: window, identifier: "envelope-groceries")
        essentials.click()
        XCTAssertTrue(window.buttons["envelope-groceries"].waitForNonExistence(timeout: 3))

        let savings = control("open-savings", in: window)
        if !savings.isHittable { scrollPlanDown(in: window) }
        savings.click()
        window.buttons["envelope-japan"].click()
        assertAmount("$1,320", in: window, identifier: "envelope-balance")
        window.buttons["record-saving"].click()
        amount.click()
        amount.typeKey("a", modifierFlags: .command)
        amount.typeText("25")
        app.buttons["commit-plan"].click()
        assertAmount("$1,345", in: window, identifier: "envelope-balance")
        control("close-inspector", in: window).click()
        assertAmount("$225", in: window, identifier: "open-savings")
    }

    func testDarkPlanAndInspector() {
        continueAfterFailure = false
        let app = launch(appearance: "dark")
        let window = app.windows["plan"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        assertAmount("$290", in: window, identifier: "open-flexible")
        attach(window, named: "Monthly plan - dark")
        control("open-flexible", in: window).click()
        window.buttons["envelope-dates"].click()
        assertAmount("$116", in: window, identifier: "envelope-balance")
        attach(window, named: "Dates inspector - dark")
    }

    func testReceivedIncomeBecomesAvailableToAssign() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        XCTAssertTrue(sidebarItem("Plan", in: window).isHittable)
        XCTAssertTrue(sidebarItem("Transactions", in: window).isHittable)
        assertAmount("$3,440", in: window, identifier: "monthly-allowance")
        XCTAssertFalse(sidebarItem("Income", in: window).exists)
        let income = control("open-income", in: window)
        scrollPlanDown(in: window)
        XCTAssertTrue(income.waitForExistence(timeout: 3))
        XCTAssertLessThan(window.staticTexts["Total Expenses"].frame.minY, income.frame.minY)
        XCTAssertLessThan(income.frame.minY, control("plan-grand-total", in: window).frame.minY)
        assertAmount("$3,440", in: window, identifier: "open-income")
        XCTAssertFalse(window.buttons["envelope-otherIncome"].exists)
        income.click()

        let otherIncome = window.buttons["envelope-otherIncome"]
        XCTAssertTrue(otherIncome.waitForExistence(timeout: 3))
        otherIncome.click()
        let record = window.buttons["record-income"]
        XCTAssertTrue(record.waitForExistence(timeout: 3))
        attach(window, named: "Other income inspector")
        record.click()

        let amount = app.textFields["income-amount"]
        amount.click()
        amount.typeText("60")
        control("deposit-account", in: app).click()
        app.menuItems["Bank of Rosie Checking"].click()
        app.buttons["save-income"].click()
        let deposit = window.buttons.matching(identifier: "income-deposit")
            .matching(NSPredicate(format: "label CONTAINS %@", "$60")).firstMatch
        XCTAssertTrue(deposit.waitForExistence(timeout: 3))
        deposit.click()
        amount.click()
        amount.typeKey("a", modifierFlags: .command)
        amount.typeText("65")
        app.buttons["save-income"].click()
        assertAmount("$3,505", in: window, identifier: "monthly-allowance")

        let updated = window.buttons.matching(identifier: "income-deposit")
            .matching(NSPredicate(format: "label CONTAINS %@", "$65")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 3))
        updated.click()
        app.buttons["delete-income"].click()
        app.buttons["Delete Deposit"].click()
        control("close-inspector", in: window).click()
        income.click()
        XCTAssertTrue(otherIncome.waitForNonExistence(timeout: 3))
        assertAmount("$3,440", in: window, identifier: "monthly-allowance")
        assertAmount("$3,440", in: window, identifier: "open-income")
        attach(window, named: "Monthly plan after income")
    }

    func testAccountInspectorIsInsetAndSavesEditsLive() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        sidebarItem("Accounts", in: window).click()

        let editButtons = window.buttons.matching(identifier: "edit-account")
        func account(_ name: String) -> XCUIElement {
            editButtons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        }
        let checking = account("Bank of Rosie Checking")
        let saving = account("Bank of Rosie Saving")
        XCTAssertTrue(checking.waitForExistence(timeout: 3))
        checking.click()

        let displayName = window.textFields["account-display-name"]
        XCTAssertTrue(displayName.waitForExistence(timeout: 3))
        XCTAssertFalse(window.sheets.firstMatch.exists)
        XCTAssertEqual(displayName.value as? String, "Bank of Rosie Checking")
        let inspector = settled(window.scrollViews["account-inspector"])
        XCTAssertGreaterThan(window.frame.maxX - inspector.frame.maxX, 5)
        XCTAssertFalse(window.buttons["Save changes"].exists)

        let institution = window.textFields["account-institution"]
        institution.click()
        inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).click()
        app.typeKey("x", modifierFlags: [])
        XCTAssertEqual(institution.value as? String, "Bank of Rosie")

        displayName.click()
        displayName.typeKey("a", modifierFlags: .command)
        displayName.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        XCTAssertTrue(account("Bank of Rosie Checking").exists)
        displayName.typeText("Household Checking")
        let renamed = account("Household Checking")
        XCTAssertTrue(renamed.waitForExistence(timeout: 3))

        saving.click()
        XCTAssertEqual(displayName.value as? String, "Bank of Rosie Saving")
        renamed.click()
        XCTAssertEqual(displayName.value as? String, "Household Checking")
        window.buttons["close-account-inspector"].click()
        XCTAssertTrue(displayName.waitForNonExistence(timeout: 3))
        XCTAssertTrue(window.buttons["View Household Checking transactions"].exists)
    }

    func testAccountTransactionsShowSignedPurchasesAndEditableDeposits() {
        continueAfterFailure = false
        let app = launch(appearance: "dark", sampleHousehold: true)
        let window = app.windows["plan"]
        sidebarItem("Accounts", in: window).click()
        let checking = window.buttons["View Bank of Rosie Checking transactions"]
        XCTAssertTrue(checking.waitForExistence(timeout: 3))
        checking.click()
        XCTAssertTrue(control("activity-account-scope", in: window).waitForExistence(timeout: 3))
        window.buttons["Amount"].click()

        let credits = window.buttons.matching(identifier: "transaction-credit")
        let paycheck = credits.matching(NSPredicate(format: "label CONTAINS %@", "Nov 15")).firstMatch
        XCTAssertTrue(paycheck.waitForExistence(timeout: 3))
        XCTAssertTrue(paycheck.label.contains("+$2,100 credit"))
        let debit = window.buttons.matching(identifier: "transaction-debit").firstMatch
        XCTAssertTrue(debit.exists)
        XCTAssertTrue(debit.label.contains("-$"))
        XCTAssertTrue(debit.label.contains("debit"))

        let search = window.textFields["Find a transaction"]
        search.click()
        search.typeText("Paychecks")
        XCTAssertTrue(debit.waitForNonExistence(timeout: 3))
        paycheck.click()
        let amount = app.textFields["income-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        amount.click()
        amount.typeKey("a", modifierFlags: .command)
        amount.typeText("2200")
        app.buttons["save-income"].click()
        let updated = credits.matching(NSPredicate(format: "label CONTAINS %@", "+$2,200 credit")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 3))
        XCTAssertEqual(credits.count, 2)
        updated.click()
        app.buttons["delete-income"].click()
        app.buttons["Delete Deposit"].click()
        XCTAssertTrue(updated.waitForNonExistence(timeout: 3))
        XCTAssertEqual(credits.count, 1)
    }

    func testTransactionsExpandByAccount() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        openTransactions(in: window)
        let account = window.radioButtons["Account"]
        XCTAssertTrue(account.waitForExistence(timeout: 3))
        account.click()

        func group(_ name: String) -> XCUIElement {
            window.descendants(matching: .any).matching(NSPredicate(
                format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "activity-account-group-", name
            )).firstMatch
        }
        func debit(_ merchant: String) -> XCUIElement {
            window.buttons.matching(identifier: "transaction-debit")
                .matching(NSPredicate(format: "label CONTAINS %@", merchant)).firstMatch
        }
        func transfer(_ amount: String) -> XCUIElement {
            window.buttons.matching(identifier: "transaction-transfer")
                .matching(NSPredicate(format: "label CONTAINS %@", "+\(amount) credit")).firstMatch
        }
        let creditCard = group("Bank of Rosie Credit Card")
        let savings = group("Bank of Rosie Saving")
        XCTAssertTrue(creditCard.waitForExistence(timeout: 3))
        XCTAssertTrue(savings.exists)
        XCTAssertTrue(group("Bank of Rosie Checking").exists)
        XCTAssertTrue(creditCard.label.contains("+$445.01"))
        XCTAssertTrue(savings.label.contains("+$250"))

        creditCard.click()
        XCTAssertTrue(debit("Netflix").waitForExistence(timeout: 3))
        XCTAssertTrue(debit("Neighborhood Fitness").exists)
        XCTAssertTrue(transfer("$500").exists)
        XCTAssertFalse(debit("Evergreen Insurance").exists)
        creditCard.click()
        XCTAssertTrue(debit("Netflix").waitForNonExistence(timeout: 3))

        savings.click()
        XCTAssertTrue(transfer("$200").waitForExistence(timeout: 3))
        XCTAssertTrue(transfer("$50").exists)
        XCTAssertFalse(debit("Evergreen Insurance").exists)

        control("budget-month", in: window).click()
        app.menuItems["September"].click()
        account.click()
        XCTAssertTrue(savings.waitForExistence(timeout: 3))
        XCTAssertTrue(savings.label.contains("+$100"))
        savings.click()
        XCTAssertTrue(debit("Riverside Auto Repair").waitForExistence(timeout: 3))
        XCTAssertTrue(transfer("$300").exists)
        XCTAssertTrue(transfer("$50").exists)
    }

    func testRecordRefundFromPurchaseAndReturnToItsOriginal() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        openTransactions(in: window)
        let purchase = window.buttons.matching(identifier: "transaction-debit")
            .matching(NSPredicate(format: "label CONTAINS %@", "November rent")).firstMatch
        XCTAssertTrue(purchase.waitForExistence(timeout: 3))
        purchase.click()
        XCTAssertTrue(window.staticTexts["Debit · Purchase"].waitForExistence(timeout: 3))
        settled(window.buttons["record-refund"]).click()

        let amount = app.textFields["refund-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Credit · Refund"].exists)
        let submit = app.buttons["save-refund"]
        XCTAssertEqual(submit.label, "Record Refund")
        amount.click()
        amount.typeText("20")
        submit.click()
        let linked = window.buttons["linked-refund"]
        XCTAssertTrue(linked.waitForExistence(timeout: 3))
        linked.click()
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertEqual(submit.label, "Done")
        amount.click()
        amount.typeKey("a", modifierFlags: .command)
        amount.typeText("999999")
        XCTAssertFalse(submit.isEnabled)
        XCTAssertTrue(text(of: app.staticTexts["refund-amount-limit"]).contains("or less"))
        app.buttons["Cancel"].click()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 3))

        linked.click()
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertEqual(amount.value as? String, "20.00")
        amount.click()
        amount.typeKey("a", modifierFlags: .command)
        amount.typeText("25")
        submit.click()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 3))
        linked.click()
        settled(linkButton("view-refund-purchase", in: app)).click()
        XCTAssertTrue(window.staticTexts["Debit · Purchase"].waitForExistence(timeout: 3))

        window.buttons["Done"].click()
        let credit = window.buttons.matching(identifier: "transaction-credit")
            .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Refund · November rent", "+$25 credit"))
            .firstMatch
        XCTAssertTrue(credit.waitForExistence(timeout: 3))
    }

    func testIncomeDisclosureKeepsItsOwnStateForEachPlanMonth() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        let month = control("budget-month", in: window)
        let income = control("open-income", in: window)
        let paychecks = window.buttons["envelope-paychecks"]
        scrollPlanDown(in: window)
        assertAmount("$144.66 short", in: window, identifier: "plan-grand-total")
        assertAmount("Tentative", in: window, identifier: "plan-grand-total")
        let rollover = control("month-rollover", in: window)
        XCTAssertTrue(rollover.exists)
        rollover.click()
        XCTAssertTrue(window.staticTexts["October hasn’t closed. Grand Total includes this estimate."].exists)
        rollover.click()
        XCTAssertTrue(income.waitForExistence(timeout: 5))
        income.click()
        XCTAssertTrue(paychecks.waitForExistence(timeout: 3))

        month.click()
        app.menuItems["October"].click()
        XCTAssertTrue(window.staticTexts["October 2026"].waitForExistence(timeout: 5))
        XCTAssertFalse(paychecks.exists)

        month.click()
        app.menuItems["November"].click()
        XCTAssertTrue(window.staticTexts["November 2026"].waitForExistence(timeout: 5))
        XCTAssertTrue(paychecks.waitForExistence(timeout: 3))
    }

    func testReviewCloseAndReopenTheSelectedPastMonth() {
        continueAfterFailure = false
        let app = launch(appearance: "light", sampleHousehold: true)
        let window = app.windows["plan"]
        let review = window.buttons["review-month"]
        XCTAssertTrue(window.staticTexts["November 2026"].waitForExistence(timeout: 5))
        XCTAssertFalse(review.exists)
        control("budget-month", in: window).click()
        app.menuItems["October"].click()

        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertEqual(review.label, "Review October")
        review.click()
        let title = app.staticTexts["month-review-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.label, "Review October 2026")
        XCTAssertTrue(app.staticTexts["$27.43 under budget"].exists)
        XCTAssertTrue(app.staticTexts["$27.43 left"].exists)
        app.buttons["close-month"].click()

        let status = control("month-review-status", in: window)
        XCTAssertTrue(status.waitForExistence(timeout: 3))
        XCTAssertEqual(review.label, "View October review")
        review.click()
        XCTAssertTrue(app.buttons["reopen-month"].waitForExistence(timeout: 3))
        app.buttons["reopen-month"].click()
        XCTAssertTrue(status.waitForNonExistence(timeout: 3))
        XCTAssertEqual(review.label, "Review October")
    }

    func testPurchaseMovesBetweenEnvelopes() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let dates = window.buttons["envelope-dates"]
        XCTAssertFalse(dates.exists)
        assertAmount("$290", in: window, identifier: "open-flexible")
        assertAmount("$89", in: window, identifier: "open-flexible")
        attach(window, named: "Monthly plan - light")

        control("open-flexible", in: window).click()
        XCTAssertTrue(dates.waitForExistence(timeout: 3))
        dates.click()
        assertAmount("$116", in: window, identifier: "envelope-balance")
        attach(window, named: "Dates inspector - light")
        control("close-inspector", in: window).click()
        XCTAssertTrue(control("envelope-balance", in: window).waitForNonExistence(timeout: 3))
        dates.click()
        settled(window.buttons["add-purchase"]).click()

        let merchant = app.textFields["purchase-merchant"]
        XCTAssertTrue(merchant.waitForExistence(timeout: 4))
        XCTAssertEqual(control("purchase-pocket", in: app).value as? String, "Choose an envelope")
        app.typeText("Sunday bakery")
        XCTAssertEqual(merchant.value as? String, "Sunday bakery")
        let amount = app.textFields["purchase-amount"]
        amount.click()
        amount.typeText("8.25")
        let save = app.buttons["save-purchase"]
        XCTAssertFalse(save.isEnabled)
        control("purchase-pocket", in: app).click()
        app.popovers.buttons["Dates"].click()
        XCTAssertFalse(save.isEnabled)
        control("purchase-account", in: app).click()
        app.buttons["Bank of Rosie Checking"].click()
        XCTAssertFalse(save.isEnabled)
        control("category", in: app).click()
        let categorySearch = app.textFields["Search categories"]
        XCTAssertTrue(categorySearch.waitForExistence(timeout: 3))
        categorySearch.typeText("bakery")
        app.buttons["category-bakery"].click()
        attach(window, named: "New purchase")
        XCTAssertTrue(save.isEnabled)
        save.click()
        assertAmount("$107.75", in: window, identifier: "envelope-balance")
        control("close-inspector", in: window).click()
        assertAmount("$97.25", in: window, identifier: "open-flexible")

        sidebarItem("Transactions", in: window).click()
        let purchase = window.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "Sunday bakery", "Sunday bakery")
        ).firstMatch
        XCTAssertTrue(purchase.waitForExistence(timeout: 4))
        purchase.click()
        settled(control("purchase-pocket", in: app)).click()
        app.buttons["Everyday treats"].click()
        window.buttons["Done"].click()

        sidebarItem("Plan", in: window).click()
        if !dates.exists {
            control("open-flexible", in: window).click()
        }
        dates.click()
        assertAmount("$116", in: window, identifier: "envelope-balance")
        control("close-inspector", in: window).click()
        assertAmount("$97.25", in: window, identifier: "open-flexible")
    }

    func testHomeShowsFreeToSpendAndOpensAnObligationInThePlan() {
        continueAfterFailure = false
        let app = launch(appearance: "light", startPage: "home")
        let window = app.windows["plan"]
        // $3,440 received, $1,917.42 spent and $200 saved leave $1,322.58.
        // Groceries still need $371.58 and the two goals $150.
        assertAmount("$801", in: window, identifier: "free-to-spend")
        assertAmount("$1,322.58", in: window, identifier: "home-cash")
        attach(window, named: "Home")

        let japan = control("obligation-japan", in: window)
        XCTAssertTrue(japan.waitForExistence(timeout: 3))
        japan.click()
        assertAmount("$1,320", in: window, identifier: "envelope-balance")
    }

    func testHomeAllTransactionsUnderlinesOnHoverAndOpensTransactions() throws {
        continueAfterFailure = false
        let app = launch(appearance: "dark", startPage: "home")
        let window = app.windows["plan"]
        XCTAssertTrue(control("free-to-spend", in: window).waitForExistence(timeout: 8))
        let link = linkButton("home-transactions", in: window)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        if !link.isHittable {
            window.scrollViews["home-content"].firstMatch
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .scroll(byDeltaX: 0, deltaY: -380)
        }
        XCTAssertTrue(link.isHittable)
        let outside = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        outside.hover()
        let resting = link.screenshot().pngRepresentation

        link.hover()
        let highlights = NSPredicate { _, _ in link.screenshot().pngRepresentation != resting }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: highlights, object: nil)],
                                      timeout: 3), .completed, "All transactions should underline on hover")
        let hovered = link.screenshot()
        let before = try XCTUnwrap(NSBitmapImageRep(data: resting))
        let after = try XCTUnwrap(NSBitmapImageRep(data: hovered.pngRepresentation))
        XCTAssertEqual(after.pixelsHigh, before.pixelsHigh)
        XCTAssertEqual(after.bytesPerRow, before.bytesPerRow)
        let beforePixels = try XCTUnwrap(before.bitmapData)
        let afterPixels = try XCTUnwrap(after.bitmapData)
        let changedRows = (0..<before.pixelsHigh).filter { row in
            let offset = row * before.bytesPerRow
            return memcmp(beforePixels + offset, afterPixels + offset, before.bytesPerRow) != 0
        }
        XCTAssertFalse(changedRows.isEmpty)
        XCTAssertTrue(changedRows.allSatisfy { $0 >= before.pixelsHigh * 3 / 4 },
                      "Only the underline area should change, not the background behind the text")
        let attachment = XCTAttachment(screenshot: hovered)
        attachment.name = "All transactions hovered"
        attachment.lifetime = .keepAlways
        add(attachment)
        outside.hover()
        let clears = NSPredicate { _, _ in link.screenshot().pngRepresentation == resting }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: clears, object: nil)],
                                      timeout: 3), .completed, "The highlight should clear when the pointer leaves")

        link.click()
        XCTAssertTrue(control("new-purchase", in: app).waitForExistence(timeout: 5))
    }

    func testHomeFitsTheSampleHouseholdInDarkAndCompactWindows() {
        continueAfterFailure = false
        let app = launch(appearance: "dark", sampleHousehold: true, startPage: "home")
        let window = app.windows["plan"]
        XCTAssertTrue(control("free-to-spend", in: window).waitForExistence(timeout: 5))
        XCTAssertTrue(control("home-month-december", in: window).exists)
        attach(window, named: "Home - dark")

        resize(window, width: 780, height: 690)
        XCTAssertTrue(control("free-to-spend", in: window).isHittable)
        XCTAssertTrue(control("obligation-housing", in: window).exists)
        attach(window, named: "Home - compact")
    }

    func testSmallWindowDismissesInspectorWithEscape() {
        continueAfterFailure = false
        let app = launch(appearance: "light")
        let window = app.windows["plan"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        resize(window, width: 751, height: 513)
        defer { resize(window, width: 1040, height: 690) }
        XCTAssertLessThanOrEqual(window.frame.width, 800)
        XCTAssertLessThanOrEqual(window.frame.height, 600)
        control("open-flexible", in: window).click()
        window.buttons["envelope-dates"].click()
        assertAmount("$116", in: window, identifier: "envelope-balance")
        attach(window, named: "Dates inspector - compact")
        window.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(control("envelope-balance", in: window).waitForNonExistence(timeout: 3))
    }

    private func launch(appearance: String, sampleHousehold: Bool = false, startPage: String = "plan") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-TritonUITest", "YES", "-Budget.Appearance", appearance, "-ApplePersistenceIgnoreState", "YES",
                               "-TritonStartPage", startPage]
        if sampleHousehold { app.launchArguments.append("-TritonSampleHousehold") }
        app.launch()
        let window = app.windows["plan"]
        if window.waitForExistence(timeout: 8), abs(window.frame.width - 1040) > 5 {
            resize(window, width: 1040, height: 690)
        }
        return app
    }

    private func resize(_ window: XCUIElement, width: CGFloat, height: CGFloat) {
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -2, dy: -2))
        let destination = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: width - 2, dy: height - 2))
        corner.click(forDuration: 0.3, thenDragTo: destination)
    }

    /// Sidebar rows carry no identifier from `Tab.accessibilityIdentifier`, so find them by title.
    private func sidebarItem(_ title: String, in container: XCUIElement) -> XCUIElement {
        container.outlines["Sidebar"].staticTexts.matching(NSPredicate(format: "value == %@", title)).firstMatch
    }

    private func control(_ identifier: String, in container: XCUIElement) -> XCUIElement {
        container.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Waits until the element exists, can be clicked and has stopped moving. Inspectors and the
    /// filter pane slide in, and a click sent while they move can land beside the control.
    @discardableResult
    private func settled(
        _ element: XCUIElement, timeout: TimeInterval = 3, file: StaticString = #filePath, line: UInt = #line
    ) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), file: file, line: line)
        let deadline = Date().addingTimeInterval(timeout)
        var last = element.frame
        var stableSamples = 0
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            let frame = element.frame
            if frame == last, element.isHittable {
                stableSamples += 1
                if stableSamples >= 3 { return element }
            } else {
                stableSamples = 0
                last = frame
            }
        }
        XCTFail("\(element) did not settle", file: file, line: line)
        return element
    }

    /// Buttons drawn with the link style are links to accessibility on macOS 27 and buttons before it.
    private func linkButton(_ titleOrIdentifier: String, in container: XCUIElement) -> XCUIElement {
        container.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %lu OR elementType == %lu) AND (label == %@ OR identifier == %@)",
            XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.link.rawValue,
            titleOrIdentifier, titleOrIdentifier
        )).firstMatch
    }

    /// The disclosure style reports "Expanded" or "Collapsed" before macOS 27, which exposes it as a
    /// native disclosure triangle whose value is 1 or 0.
    private func isExpanded(_ element: XCUIElement) -> Bool? {
        switch element.value {
        case let state as String: state == "Expanded" ? true : state == "Collapsed" ? false : nil
        case let state as NSNumber: state.boolValue
        default: nil
        }
    }

    /// Static text reports its string as the label before macOS 27 and as the value from it on.
    private func text(of element: XCUIElement) -> String {
        element.label.isEmpty ? (element.value as? String ?? "") : element.label
    }

    private func scrollPlanDown(in window: XCUIElement) {
        let content = window.scrollViews["plan-month-content"].firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 3))
        content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).scroll(byDeltaX: 0, deltaY: -435)
    }

    private func openTransactions(in window: XCUIElement) {
        let transactions = window.staticTexts.matching(
            NSPredicate(format: "label == %@ OR value == %@", "Transactions", "Transactions")
        ).firstMatch
        XCTAssertTrue(transactions.waitForExistence(timeout: 3))
        transactions.click()
    }

    private func assertAmount(
        _ expected: String, in window: XCUIElement, identifier: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let matches = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", expected, expected)
        let scoped = window.descendants(matching: .any).matching(identifier: identifier)
        XCTAssertTrue(scoped.matching(matches).firstMatch.waitForExistence(timeout: 5),
                      "Expected \(expected) in \(identifier)", file: file, line: line)
    }

    private func attach(_ window: XCUIElement, named name: String) {
        // The macOS XCTest runner can launch without a local WindowServer connection.
        _ = NSApplication.shared
        _ = NSScreen.main
        if !window.sheets.firstMatch.exists {
            // Keep the window preview clear of incidental row hover highlights.
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.18)).hover()
        }
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
