import XCTest
@testable import Triton

@MainActor
final class CashOutlookTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func day(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testFreeToSpendIsCashLeftAfterBillsAndGoalsStillOwed() {
        let outlook = Budget.inMemory().cashOutlook

        // $3,440 received less $1,917.42 spent and $200 set aside.
        XCTAssertEqual(outlook.cash, 132_258)
        XCTAssertEqual(outlook.rollover, .unavailable)
        // Rent is paid. Groceries have $371.58 left of their plan.
        XCTAssertEqual(outlook.billsDue, 37_158)
        XCTAssertEqual(outlook.goalsDue, 15_000)
        XCTAssertEqual(outlook.freeToSpend, 80_100)
        XCTAssertEqual(outlook.expectedIncome, 16_000)
        XCTAssertEqual(outlook.daysLeft, 10)
        XCTAssertEqual(outlook.monthEnd, day(11, 30))
        XCTAssertEqual(outlook.dailyAllowance, 8_010)
    }

    func testBillsAndGoalsShareOneTimelineOrderedByDueDate() throws {
        let outlook = Budget.inMemory().cashOutlook
        let november = try XCTUnwrap(outlook.months.first)

        XCTAssertTrue(november.isCurrent)
        XCTAssertFalse(november.isEstimate)
        XCTAssertEqual(november.obligations.map(\.pocket), [.housing, .emergency, .groceries, .japan])
        XCTAssertEqual(november.obligations.map(\.kind), [.bill, .goal, .bill, .goal])
        XCTAssertEqual(november.owed, 52_158)
        XCTAssertEqual(november.leftover, 96_100)

        let rent = november.obligations[0]
        XCTAssertTrue(rent.isCovered)
        XCTAssertTrue(rent.followsUsualDay)
        XCTAssertEqual(rent.due, day(11, 1))
        let groceries = november.obligations[2]
        XCTAssertFalse(groceries.followsUsualDay)
        XCTAssertEqual(groceries.due, day(11, 30))
        XCTAssertEqual(groceries.remaining, 37_158)
    }

    func testUnplannedMonthsRepeatTheLatestPlanUntilTheyHaveTheirOwn() throws {
        let budget = Budget.inMemory()
        var outlook = budget.cashOutlook
        XCTAssertEqual(outlook.months.count, 4)
        for month in outlook.months.dropFirst() {
            XCTAssertTrue(month.isEstimate)
            XCTAssertEqual(month.cash, 0)
            XCTAssertEqual(month.expectedIncome, 360_000)
            XCTAssertEqual(month.owed, 255_000)
            XCTAssertEqual(month.leftover, 105_000)
            XCTAssertTrue(month.obligations.allSatisfy(\.isEstimate))
        }
        let rent = try XCTUnwrap(outlook.months[1].obligations.first)
        XCTAssertEqual(rent.pocket, .housing)
        XCTAssertEqual(rent.due, day(12, 1))

        budget.selectMonth(day(12, 1))
        XCTAssertTrue(budget.changePlan(to: 200_000, for: .paychecks))
        outlook = budget.cashOutlook
        // December's own income replaces the estimate. Its bills still repeat November.
        XCTAssertEqual(outlook.months[1].expectedIncome, 200_000)
        XCTAssertEqual(outlook.months[1].leftover, -55_000)
        XCTAssertTrue(outlook.months[1].isEstimate)
        XCTAssertEqual(outlook.months[2].expectedIncome, 200_000)
        // The home screen stays on today's month whichever month is selected.
        XCTAssertEqual(outlook.freeToSpend, 80_100)
    }

    func testSpendingAndGoalPaceDescribeTheCurrentMonth() {
        let outlook = Budget.inMemory().cashOutlook

        XCTAssertEqual(outlook.spending.map(\.pocket), [.housing, .groceries, .dates, .treats])
        XCTAssertEqual(outlook.spending.map(\.spent), [160_000, 22_842, 8_400, 500])
        XCTAssertEqual(outlook.spentThisMonth, 191_742)

        XCTAssertEqual(outlook.goals, [
            // $3,200 to go, of which $20 is still planned this month: 46 more months at $70.
            .init(pocket: .emergency, saved: 280_000, target: 600_000, monthlyPace: 7_000, reached: day(9, 1, year: 2030)),
            // $1,680 to go, of which $130 is still planned this month: 6 more months at $280.
            .init(pocket: .japan, saved: 132_000, target: 300_000, monthlyPace: 28_000, reached: day(5, 1, year: 2027))
        ])
    }

    func testSampleHouseholdUsesLastMonthToDateBillsAndCountsTheTentativeRollover() throws {
        let budget = Budget.inMemory(sampleHousehold: true)
        let outlook = budget.cashOutlook

        guard case .tentative = outlook.rollover else { return XCTFail("October has not been closed") }
        let review = budget.reviewSummary(for: budget.currentMonth)
        XCTAssertEqual(outlook.cash, review.totals.planBalance(including: review.rollover))
        XCTAssertEqual(outlook.freeToSpend, outlook.cash - Decimal(outlook.billsDue) - Decimal(outlook.goalsDue))

        let december = outlook.months[1]
        XCTAssertTrue(december.isEstimate)
        let insurance = try XCTUnwrap(december.obligations.first { $0.pocket == .carInsurance })
        XCTAssertEqual(insurance.due, day(12, 7))
        XCTAssertEqual(insurance.amount, 14_500)
        // Several grocery trips a month have no usual day.
        let groceries = try XCTUnwrap(december.obligations.first { $0.pocket == .groceries })
        XCTAssertEqual(groceries.due, day(12, 31))
    }
}
