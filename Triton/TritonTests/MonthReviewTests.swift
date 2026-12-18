import SwiftData
import XCTest
@testable import Triton

@MainActor
final class MonthReviewTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ month: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: 1, hour: 12))!
    }

    private func makeBudget(sampleHousehold: Bool = true, url: URL? = nil) throws -> Budget {
        try Budget(container: TritonSchema.container(inMemory: url == nil, url: url), legacyDefaults: nil,
                   sampleHousehold: sampleHousehold, referenceDate: date(12))
    }

    func testCloseSavesSelectedOverspentMonthWithoutChangingLedgerAndReopenPersists() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "household.store")
        let reviewed: MonthReviewTotals
        do {
            let budget = try makeBudget(url: url)
            let current = budget.month
            XCTAssertFalse(budget.closeMonth(current, reviewing: budget.reviewTotals(for: current)))
            let future = try XCTUnwrap(budget.months.last)
            XCTAssertFalse(budget.closeMonth(future, reviewing: budget.reviewTotals(for: future)))
            budget.selectMonth(date(11))
            let november = budget.month
            let purchases = budget.purchases
            let deposits = budget.receipts(for: .paychecks)
            let allocations = Pocket.builtIns.map(budget.planned)
            let available = budget.available
            reviewed = budget.reviewTotals(for: november)
            XCTAssertEqual(reviewed.expenses, .init(planned: 420_000, actual: 437_209))
            XCTAssertEqual(reviewed.income.actual, 420_000)
            XCTAssertEqual(reviewed.expenseResult, "$172.09 over budget")
            XCTAssertEqual(reviewed.net, -17_209)
            XCTAssertEqual(reviewed.netResult, "$172.09 short")
            XCTAssertTrue(budget.closeMonth(november, reviewing: reviewed))
            XCTAssertEqual(november.reviewedTotals, reviewed)
            XCTAssertNil(current.reviewedTotals)
            XCTAssertEqual(budget.purchases, purchases)
            XCTAssertEqual(budget.receipts(for: .paychecks), deposits)
            XCTAssertEqual(Pocket.builtIns.map(budget.planned), allocations)
            XCTAssertEqual(budget.available, available)
            XCTAssertFalse(budget.canUndoTransaction)
        }
        do {
            let budget = try makeBudget(url: url)
            XCTAssertEqual(budget.rollover(for: budget.month), -17_209)
            XCTAssertTrue(budget.transactionEntries.isEmpty)
            budget.selectMonth(date(11))
            XCTAssertEqual(budget.month.reviewedTotals, reviewed)
            XCTAssertTrue(budget.reopenMonth(budget.month))
        }
        let budget = try makeBudget(url: url)
        XCTAssertNil(budget.rollover(for: budget.month))
        budget.selectMonth(date(11))
        XCTAssertNil(budget.month.reviewedTotals)
        XCTAssertEqual(budget.reviewTotals(for: budget.month), reviewed)
    }

    func testAugustSurplusAndSeptemberDeficitRollForwardWithTheSameSign() throws {
        let budget = try makeBudget()
        let empty = budget.reviewTotals(for: budget.month)
        XCTAssertEqual(empty.net, 0)
        XCTAssertEqual(empty.netResult, "$0 · Balanced")
        XCTAssertEqual(empty.expenseResult, "On budget")

        budget.selectMonth(date(8))
        let august = budget.month
        let augustReview = budget.reviewTotals(for: august)
        XCTAssertEqual(budget.rolloverStatus(for: august), .unavailable)
        XCTAssertEqual(augustReview.expenses, .init(planned: 420_000, actual: 408_862))
        XCTAssertEqual(augustReview.net, 11_138)
        XCTAssertEqual(augustReview.netResult, "$111.38 left")

        budget.selectMonth(date(9))
        let september = budget.month
        let tentative = budget.reviewSummary(for: september)
        XCTAssertEqual(tentative.rollover, .tentative(11_138, previousMonth: august.periodKey, needsReview: false))
        XCTAssertEqual(tentative.rollover.displayValue, "$111.38 · Tentative")
        XCTAssertEqual(tentative.rollover.tentativeExplanation,
                       "August hasn’t closed. This estimate is excluded from available funds.")
        XCTAssertEqual(budget.rolloverStatus(for: september, includingTentative: false), .unavailable)
        XCTAssertNil(tentative.totals.rollover)
        XCTAssertEqual(tentative.totals.availableFunds, 420_000)
        XCTAssertEqual(tentative.totals.net, -24_558)
        XCTAssertEqual(tentative.totals.planBalance(including: tentative.rollover), -13_420)
        let october = try XCTUnwrap(budget.months.first { $0.periodKey == BudgetPeriod.key(for: date(10)) })
        let octoberEstimate = budget.reviewSummary(for: october)
        XCTAssertEqual(octoberEstimate.rollover, .tentative(-24_558, previousMonth: september.periodKey, needsReview: false))
        XCTAssertEqual(octoberEstimate.totals.planBalance(including: octoberEstimate.rollover), -21_815)
        XCTAssertTrue(budget.closeMonth(september, reviewing: tentative.totals))
        XCTAssertEqual(september.reviewedTotals, tentative.totals)

        XCTAssertTrue(budget.closeMonth(august, reviewing: augustReview))
        let data = try XCTUnwrap(august.reviewedTotalsData)
        let snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(snapshot.keys), ["groups", "income"])

        let confirmed = budget.reviewSummary(for: september)
        XCTAssertEqual(confirmed.rollover, .confirmed(11_138))
        XCTAssertEqual(confirmed.rollover.displayValue, "$111.38 · Confirmed")
        XCTAssertEqual(confirmed.totals.rollover, 11_138)
        XCTAssertEqual(confirmed.totals.availableFunds, 431_138)
        XCTAssertEqual(confirmed.totals.net, -13_420)
        XCTAssertNotEqual(september.reviewedTotals, confirmed.totals)
        XCTAssertTrue(budget.closeMonth(september, reviewing: confirmed.totals))
        let octoberConfirmed = budget.reviewSummary(for: october)
        XCTAssertEqual(octoberConfirmed.rollover, .confirmed(-13_420))
        XCTAssertEqual(octoberConfirmed.totals.planBalance(including: octoberConfirmed.rollover), -10_677)

        XCTAssertTrue(budget.reopenMonth(august))
        XCTAssertEqual(budget.rolloverStatus(for: september), tentative.rollover)
        XCTAssertNil(budget.rollover(for: october))
        let stale = budget.rolloverStatus(for: october)
        XCTAssertEqual(stale, .tentative(-24_558, previousMonth: september.periodKey, needsReview: true))
        XCTAssertEqual(stale.tentativeExplanation, "September needs review. This estimate is excluded from available funds.")
        XCTAssertEqual(september.reviewedTotals, confirmed.totals)
        XCTAssertTrue(budget.closeMonth(august, reviewing: augustReview))
        XCTAssertEqual(budget.rollover(for: october), -13_420)
    }

    func testPlanBalanceIncludesTentativeRolloverAndCountsSavingsSeparately() throws {
        let budget = try makeBudget()
        budget.selectMonth(date(10))
        let october = budget.month
        budget.selectMonth(date(11))
        let november = budget.month
        let initial = budget.reviewSummary(for: november)
        XCTAssertEqual(initial.totals.net, -17_209)
        XCTAssertEqual(initial.totals.planBalance(including: initial.rollover), -14_466)

        XCTAssertTrue(budget.changePlan(to: budget.planned(.housing) - 2_500, for: .housing))
        XCTAssertTrue(budget.changePlan(to: budget.planned(.japan) + 2_500, for: .japan))
        XCTAssertTrue(budget.contribute(1_000, to: .japan))
        let tentative = budget.reviewSummary(for: november)
        XCTAssertEqual(tentative.totals.spending, .init(planned: 410_000, actual: 429_709))
        XCTAssertEqual(tentative.totals[.savings], .init(planned: 10_000, actual: 8_500))
        XCTAssertEqual(tentative.totals.net, -18_209)
        XCTAssertEqual(tentative.totals.planBalance(including: tentative.rollover), -15_466)

        XCTAssertTrue(budget.closeMonth(october, reviewing: budget.reviewTotals(for: october)))
        let confirmed = budget.reviewSummary(for: november)
        XCTAssertEqual(confirmed.rollover, .confirmed(2_743))
        XCTAssertEqual(confirmed.totals.net, -15_466)
        XCTAssertEqual(confirmed.totals.planBalance(including: confirmed.rollover), -15_466)
    }

    func testTentativeRolloverPreservesDeficitsAndZeroAndSkipsEmptyMonths() throws {
        let budget = try makeBudget()
        let december = budget.month
        let januaryKey = try XCTUnwrap(BudgetPeriod.utc.date(byAdding: .month, value: 1, to: december.periodKey))
        let january = try XCTUnwrap(budget.months.first { $0.periodKey == januaryKey })
        XCTAssertEqual(budget.rolloverStatus(for: january).displayValue, "Unavailable")

        budget.selectMonth(date(11))
        let november = budget.month
        let estimate = budget.reviewSummary(for: december)
        XCTAssertEqual(estimate.rollover, .tentative(-17_209, previousMonth: november.periodKey, needsReview: false))
        XCTAssertEqual(estimate.rollover.displayValue, "-$172.09 · Tentative")
        XCTAssertEqual(estimate.totals.availableFunds, 0)
        var receipt = try XCTUnwrap(budget.receipts(for: .paychecks).first)
        receipt.cents += 17_209
        XCTAssertTrue(budget.save(receipt))

        let balanced = budget.rolloverStatus(for: december)
        XCTAssertEqual(balanced, .tentative(0, previousMonth: november.periodKey, needsReview: false))
        XCTAssertEqual(balanced.displayValue, "$0 · Tentative")
        XCTAssertTrue(budget.closeMonth(november, reviewing: budget.reviewTotals(for: november)))
        XCTAssertEqual(budget.rolloverStatus(for: december), .confirmed(0))
    }

    func testOnlyImmediatelyPreviousConfirmedBalanceRollsForward() throws {
        let budget = try makeBudget()
        budget.selectMonth(date(10))
        let october = budget.month
        let octoberReview = budget.reviewTotals(for: october)
        XCTAssertNil(octoberReview.rollover)
        XCTAssertEqual(octoberReview.net, 2_743)
        XCTAssertTrue(budget.closeMonth(october, reviewing: octoberReview))
        budget.selectMonth(date(12))
        XCTAssertNil(budget.rollover(for: budget.month))

        budget.selectMonth(date(11))
        let november = budget.month
        let novemberReview = budget.reviewTotals(for: november)
        XCTAssertEqual(novemberReview.income.actual, 420_000)
        XCTAssertEqual(novemberReview.rollover, 2_743)
        XCTAssertEqual(novemberReview.availableFunds, 422_743)
        XCTAssertEqual(novemberReview.net, -14_466)
        XCTAssertEqual(novemberReview.expenseResult, "$172.09 over budget")
        XCTAssertEqual(novemberReview.netResult, "$144.66 short")
        XCTAssertTrue(budget.closeMonth(november, reviewing: novemberReview))
        budget.selectMonth(date(12))
        let december = budget.month
        XCTAssertEqual(budget.rollover(for: december), -14_466)

        XCTAssertTrue(budget.reopenMonth(october))
        XCTAssertNil(budget.rollover(for: november))
        XCTAssertNil(budget.rollover(for: december))
        XCTAssertEqual(november.reviewedTotals, novemberReview)
        XCTAssertFalse(budget.closeMonth(november, reviewing: novemberReview))

        budget.selectMonth(date(10))
        var purchase = try XCTUnwrap(budget.purchases.first)
        purchase.cents += 1_000
        XCTAssertTrue(budget.editTransaction(purchase))
        XCTAssertTrue(budget.closeMonth(october, reviewing: budget.reviewTotals(for: october)))
        let refreshedNovember = budget.reviewTotals(for: november)
        XCTAssertEqual(refreshedNovember.rollover, 1_743)
        XCTAssertNotEqual(november.reviewedTotals, refreshedNovember)
        XCTAssertNil(budget.rollover(for: december))
        XCTAssertTrue(budget.closeMonth(november, reviewing: refreshedNovember))
        XCTAssertEqual(budget.rollover(for: december), -15_466)
    }

    func testTransactionChangesRequireReviewAndUndoCanRestoreConfirmedTotals() throws {
        let budget = try makeBudget()
        budget.selectMonth(date(11))
        let month = budget.month
        let reviewed = budget.reviewTotals(for: month)
        XCTAssertTrue(budget.closeMonth(month, reviewing: reviewed))
        var purchase = try XCTUnwrap(budget.purchases.first)
        purchase.notes = "Checked"
        XCTAssertTrue(budget.editTransaction(purchase))
        XCTAssertEqual(budget.reviewTotals(for: month), reviewed)
        purchase.cents += 100
        XCTAssertTrue(budget.editTransaction(purchase))
        XCTAssertNotEqual(budget.reviewTotals(for: month), reviewed)
        budget.undoTransaction()
        XCTAssertEqual(budget.reviewTotals(for: month), reviewed)

        let original = try XCTUnwrap(budget.purchase(withID: purchase.id))
        XCTAssertTrue(budget.deletePurchase(purchase.id))
        XCTAssertFalse(budget.purchases.contains { $0.id == purchase.id })
        XCTAssertNotEqual(budget.reviewTotals(for: month), reviewed)
        budget.undoTransaction()
        XCTAssertEqual(budget.purchase(withID: purchase.id), original)
        XCTAssertEqual(budget.reviewTotals(for: month), reviewed)
        budget.redoTransaction()
        XCTAssertNil(budget.purchase(withID: purchase.id))
        XCTAssertNotEqual(budget.reviewTotals(for: month), reviewed)
    }

    func testIncomeAndSavingsUseSelectedMonthAndRespectExistingFunding() throws {
        let budget = try makeBudget(sampleHousehold: false)
        let december = budget.month
        budget.selectMonth(date(11))
        let november = budget.month
        let original = budget.reviewTotals(for: november)
        let available = budget.available
        XCTAssertEqual(original[.savings], .init(planned: 35_000, actual: 20_000))
        XCTAssertTrue(budget.closeMonth(november, reviewing: original))
        var receipt = IncomeReceipt(pocket: .otherIncome, cents: 6_000, date: budget.defaultEntryDate,
                                    accountID: BankAccount.manualID)
        XCTAssertTrue(budget.save(receipt))
        XCTAssertEqual(budget.available, available + 6_000)
        XCTAssertEqual(budget.reviewTotals(for: november).income.actual, original.income.actual + 6_000)
        XCTAssertNil(budget.rollover(for: december))
        XCTAssertEqual(budget.rolloverStatus(for: december),
                       .tentative(original.net + 6_000, previousMonth: november.periodKey, needsReview: true))
        receipt.cents += 500
        XCTAssertTrue(budget.save(receipt))
        XCTAssertEqual(budget.available, available + 6_500)
        budget.selectMonth(date(12))
        XCTAssertFalse(budget.deleteIncome(receipt.id))
        XCTAssertTrue(budget.receipts(for: .otherIncome).isEmpty)
        budget.selectMonth(date(11))
        XCTAssertTrue(budget.deleteIncome(receipt.id))
        XCTAssertEqual(budget.available, available)
        XCTAssertEqual(budget.reviewTotals(for: november), original)
        XCTAssertTrue(budget.contribute(1_000, to: .japan))
        let updated = budget.reviewTotals(for: november)
        XCTAssertEqual(updated[.savings], .init(planned: 35_000, actual: 21_000))
        XCTAssertEqual(updated.net, original.net - 1_000)
        XCTAssertNotEqual(november.reviewedTotals, updated)
    }
}
