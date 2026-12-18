import XCTest
@testable import Triton

@MainActor
final class PreviewCoupleTests: XCTestCase {
    func testThePreviewCoupleOpensOnTheirOwnEnvelopesAndAccounts() throws {
        let budget = try Budget.previewCouple()

        XCTAssertEqual(budget.envelopes.count, PreviewCouple.envelopes.count)
        XCTAssertEqual(Pocket.housing.title, "Rent")
        XCTAssertEqual(budget.accounts.map(\.name).sorted(), ["Cash Rewards Card", "Joint Checking", "Online Savings"])
        XCTAssertEqual(budget.currentMonth.periodKey, BudgetPeriod.key(for: PreviewCouple.today))

        // Planned spending and savings use the whole $7,000 of take-home pay.
        let planned = PreviewCouple.envelopes.reduce(into: [BudgetGroup: Int]()) { $0[$1.group, default: 0] += $1.planned }
        XCTAssertEqual(planned[.income], 700_000)
        XCTAssertEqual(planned[.essentials, default: 0] + planned[.flexible, default: 0] + planned[.savings, default: 0], 700_000)

        // Nothing after the preview's date has happened yet.
        let latest = try XCTUnwrap(budget.purchases.map(\.date).max())
        XCTAssertLessThanOrEqual(latest, PreviewCouple.today)
    }

    func testThePreviewCoupleFillsHomeWithHistoryAndDatedGoals() throws {
        let budget = try Budget.previewCouple()
        let outlook = budget.cashOutlook

        let december = try XCTUnwrap(outlook.months.dropFirst().first)
        XCTAssertEqual(december.everyday.historyMonths, 3)
        XCTAssertFalse(december.obligations.isEmpty)
        XCTAssertEqual(december.expectedIncome, 700_000)

        // Past months are reviewed, so the $3,500 they started with carries into November.
        XCTAssertTrue(outlook.rollover.confirmedAmount.map { $0 > 0 } ?? false)
        XCTAssertGreaterThan(outlook.freeToSpend, 0)
        // Bills paid this month show as paid, including electricity, which came in under its plan.
        let november = outlook.months[0]
        for pocket in [Pocket.housing, .carInsurance, .utilities] {
            let bill = try XCTUnwrap(november.obligations.first { $0.pocket == pocket })
            XCTAssertTrue(bill.isCovered, "\(pocket.title) should be paid")
            XCTAssertTrue(bill.followsUsualDay)
        }
        // Household supplies are bought on a different day each month, so they aren't a dated bill.
        let household = try XCTUnwrap(november.obligations.first { $0.pocket.title == "Household supplies" })
        XCTAssertFalse(household.followsUsualDay)

        let japan = try XCTUnwrap(budget.planningRules.goals[.japan])
        XCTAssertEqual(japan.rule, .fixed(76_000))
        XCTAssertNotNil(japan.deadline)
        XCTAssertEqual(outlook.goals.first { $0.pocket == .emergency }?.target, 1_500_000)
    }
}
