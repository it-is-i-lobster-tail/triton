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

        let japan = try XCTUnwrap(budget.planningRules.goals[.japan])
        XCTAssertEqual(japan.rule, .fixed(76_000))
        XCTAssertNotNil(japan.deadline)
        XCTAssertEqual(outlook.goals.first { $0.pocket == .emergency }?.target, 1_500_000)
    }
}
