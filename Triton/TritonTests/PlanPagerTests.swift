import AppKit
import SwiftData
import SwiftUI
import XCTest
@testable import Triton

@MainActor
final class PlanPagerTests: XCTestCase {
    func testPlanViewportFillsTheAvailableHeight() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1350, height: 875),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        let hosting = NSHostingView(rootView: TritonRootView(budget: budget, startPage: .plan).modelContainer(budget.container))
        window.contentView = hosting
        defer { window.contentView = nil }

        func measuredHeights() throws -> (window: CGFloat, pager: CGFloat) {
            hosting.layoutSubtreeIfNeeded()
            let pager = try XCTUnwrap(horizontalScrollView(in: hosting))
            let height = pager.contentView.bounds.height
            XCTAssertGreaterThanOrEqual(height, hosting.bounds.height - 64,
                                        "The month pager should fill the space below the window toolbar")
            return (hosting.bounds.height, height)
        }

        let tall = try measuredHeights()
        window.setContentSize(NSSize(width: 1350, height: 690))
        let short = try measuredHeights()
        XCTAssertGreaterThan(tall.window - short.window, 100)
        XCTAssertEqual(tall.pager - short.pager, tall.window - short.window, accuracy: 1)
    }

    func testPlanViewportStaysAlignedThroughoutResize() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let october = try XCTUnwrap(BudgetPeriod.utc.date(byAdding: .month, value: -1, to: budget.month.periodKey))
        budget.selectMonth(october)
        let selectedIndex = try XCTUnwrap(budget.months.firstIndex { $0.periodKey == october })

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 690),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        let hosting = NSHostingView(rootView: TritonRootView(budget: budget, startPage: .plan).modelContainer(budget.container))
        window.contentView = hosting
        defer { window.contentView = nil }

        func assertAlignment() throws {
            let pager = try XCTUnwrap(horizontalScrollView(in: hosting))
            let insets = pager.contentInsets
            let viewportWidth = pager.contentView.bounds.width - insets.left - insets.right
            let leadingOffset = pager.contentView.bounds.minX + insets.left
            XCTAssertEqual(budget.month.periodKey, october)
            XCTAssertEqual(leadingOffset, CGFloat(selectedIndex) * viewportWidth, accuracy: 1,
                           "The selected month should fill the \(viewportWidth)-point viewport")
        }

        hosting.layoutSubtreeIfNeeded()
        try assertAlignment()
        for width in [1018, 953, 920, 780, 810, 929, 1094, 1236, 780, 1040] {
            window.setContentSize(NSSize(width: width, height: 690))
            hosting.layoutSubtreeIfNeeded()
            try assertAlignment()
        }
    }

    func testTransactionsPagerStartsAtTheLastPageAndHasNoFutureScrollTargets() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let months = budget.transactionMonths
        let pager = PlanMonthPager(budget: budget, months: months, accessibilityID: "transactions-month-pager") { month in
            ActivityView(budget: budget, month: month, isSelected: month === budget.month, accountID: .constant(nil)) { _ in }
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 690),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        let hosting = NSHostingView(rootView: pager.modelContainer(budget.container))
        window.contentView = hosting
        defer { window.contentView = nil }
        hosting.layoutSubtreeIfNeeded()

        let scroll = try XCTUnwrap(horizontalScrollView(in: hosting))
        let document = try XCTUnwrap(scroll.documentView)
        let viewportWidth = scroll.contentView.bounds.width - scroll.contentInsets.left - scroll.contentInsets.right
        XCTAssertEqual(document.frame.width, CGFloat(months.count) * viewportWidth, accuracy: 1)
        XCTAssertEqual(scroll.contentView.bounds.minX + scroll.contentInsets.left,
                       CGFloat(months.count - 1) * viewportWidth, accuracy: 1)
    }

    private func horizontalScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView,
           let document = scroll.documentView,
           document.frame.width > scroll.contentView.bounds.width * 2 {
            return scroll
        }
        return view.subviews.lazy.compactMap { self.horizontalScrollView(in: $0) }.first
    }
}
